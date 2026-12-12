import Foundation
import Network

/// Una TV LG encontrada en la red.
struct DiscoveredTV: Identifiable, Hashable, Codable {
    var ip: String
    var name: String?
    var model: String?
    var uuid: String?

    var id: String { uuid ?? ip }
    var title: String { name ?? model ?? "TV LG" }
}

private final class Once {
    private var done = false
    private let lock = NSLock()
    func fire() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

/// Busca TVs LG webOS en la red Wi-Fi: prueba el puerto 3001 de cada dirección
/// y luego pregunta a cada TV su nombre y modelo (UPnP/SSDP unicast).
enum Discovery {

    /// IP del iPhone en el Wi-Fi y las demás direcciones de su red /24.
    static func localHosts() -> (own: String, hosts: [String])? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var candidates: [(name: String, ip: String)] = []
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            let name = String(cString: ptr.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            candidates.append((name, String(cString: host)))
        }
        guard let pick = candidates.first(where: { $0.name == "en0" }) ?? candidates.first else { return nil }
        let parts = pick.ip.split(separator: ".")
        guard parts.count == 4 else { return nil }
        let prefix = parts[0...2].joined(separator: ".")
        let hosts = (1...254).map { "\(prefix).\($0)" }.filter { $0 != pick.ip }
        return (pick.ip, hosts)
    }

    static func portOpen(_ ip: String, _ port: UInt16, timeout: Double = 1.5) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                cont.resume(returning: false)
                return
            }
            let conn = NWConnection(host: NWEndpoint.Host(ip), port: nwPort, using: .tcp)
            let once = Once()
            let finish: (Bool) -> Void = { value in
                if once.fire() {
                    conn.cancel()
                    cont.resume(returning: value)
                }
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .cancelled, .waiting: finish(false)
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }

    /// Pregunta por SSDP (unicast) a una IP y devuelve la URL de su descripción UPnP.
    /// Usa un socket UDP sin conectar para aceptar respuestas desde cualquier puerto de la TV.
    static func ssdpLocation(_ ip: String, timeout: Double = 2) async -> String? {
        await Task.detached(priority: .utility) { () -> String? in
            let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { return nil }
            defer { close(fd) }

            var tv = timeval(tv_sec: 0, tv_usec: 300_000)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            var dest = sockaddr_in()
            dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dest.sin_family = sa_family_t(AF_INET)
            dest.sin_port = in_port_t(1900).bigEndian
            guard inet_pton(AF_INET, ip, &dest.sin_addr) == 1 else { return nil }

            let targets = ["urn:lge-com:service:webos-second-screen:1",
                           "urn:dial-multiscreen-org:service:dial:1",
                           "upnp:rootdevice"]
            for st in targets {
                let msg = "M-SEARCH * HTTP/1.1\r\nHOST: \(ip):1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: \(st)\r\n\r\n"
                let bytes = Array(msg.utf8)
                _ = withUnsafePointer(to: &dest) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(fd, bytes, bytes.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }

            let deadline = Date().addingTimeInterval(timeout)
            var buffer = [UInt8](repeating: 0, count: 4096)
            while Date() < deadline {
                var from = sockaddr_in()
                var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let n = withUnsafeMutablePointer(to: &from) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        recvfrom(fd, &buffer, buffer.count, 0, sa, &fromLen)
                    }
                }
                guard n > 0 else { continue }
                var addr = from.sin_addr
                var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &addr, &text, socklen_t(INET_ADDRSTRLEN))
                guard String(cString: text) == ip else { continue }
                let reply = String(decoding: buffer[0..<n], as: UTF8.self)
                if let location = Discovery.header("location", in: reply) { return location }
            }
            return nil
        }.value
    }

    private static func header(_ name: String, in text: String) -> String? {
        for line in text.components(separatedBy: "\r\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            if line[..<colon].trimmingCharacters(in: .whitespaces).lowercased() == name {
                return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func tag(_ name: String, in xml: String) -> String? {
        guard let open = xml.range(of: "<\(name)>"),
              let close = xml.range(of: "</\(name)>", range: open.upperBound..<xml.endIndex) else { return nil }
        let value = xml[open.upperBound..<close.lowerBound]
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// Nombre, modelo e identificador único de la TV en `ip`.
    static func identify(_ ip: String) async -> DiscoveredTV {
        var tv = DiscoveredTV(ip: ip)
        guard let location = await ssdpLocation(ip), let url = URL(string: location) else { return tv }
        let request = URLRequest(url: url, timeoutInterval: 3)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let xml = String(data: data, encoding: .utf8) else { return tv }
        tv.name = tag("friendlyName", in: xml)
        var model = tag("modelName", in: xml)
        if let number = tag("modelNumber", in: xml), number != model {
            model = [model, number].compactMap { $0 }.joined(separator: " ")
        }
        tv.model = model
        tv.uuid = tag("UDN", in: xml)?.replacingOccurrences(of: "uuid:", with: "")
        return tv
    }

    /// Recorre la red y devuelve las TVs LG webOS encontradas.
    static func scan(progress: @escaping (Double) -> Void = { _ in }) async -> [DiscoveredTV] {
        guard let local = localHosts() else { return [] }
        let hosts = local.hosts
        var open: [String] = []
        var checked = 0
        let chunkSize = 48
        for start in stride(from: 0, to: hosts.count, by: chunkSize) {
            let chunk = Array(hosts[start..<min(start + chunkSize, hosts.count)])
            let hits = await withTaskGroup(of: String?.self, returning: [String].self) { group in
                for ip in chunk {
                    group.addTask { await portOpen(ip, 3001) ? ip : nil }
                }
                var result: [String] = []
                for await hit in group { if let hit { result.append(hit) } }
                return result
            }
            open.append(contentsOf: hits)
            checked += chunk.count
            let fraction = Double(checked) / Double(hosts.count)
            await MainActor.run { progress(fraction * 0.9) }
        }

        let tvs = await withTaskGroup(of: DiscoveredTV.self, returning: [DiscoveredTV].self) { group in
            for ip in open { group.addTask { await identify(ip) } }
            var result: [DiscoveredTV] = []
            for await tv in group { result.append(tv) }
            return result
        }
        await MainActor.run { progress(1) }
        return tvs.sorted {
            ($0.ip.split(separator: ".").last.flatMap { Int($0) } ?? 0) <
            ($1.ip.split(separator: ".").last.flatMap { Int($0) } ?? 0)
        }
    }
}
