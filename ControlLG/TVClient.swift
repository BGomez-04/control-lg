import Foundation
import SwiftUI

/// Acepta el certificado propio de la TV LG (no está firmado por una autoridad pública).
/// Esta sesión solo se usa para hablar con la TV de la red local.
final class TVTrustDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    private func trust(_ challenge: URLAuthenticationChallenge,
                       _ completion: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let serverTrust = challenge.protectionSpace.serverTrust {
            completion(.useCredential, URLCredential(trust: serverTrust))
        } else {
            completion(.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        trust(challenge, completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        trust(challenge, completionHandler)
    }
}

struct TVItem: Identifiable, Hashable {
    let id: String
    let title: String
}

enum TVState: Equatable {
    case disconnected
    case connecting
    case waitingPrompt
    case waitingPin
    case connected
    case failed(String)

    var text: String {
        switch self {
        case .disconnected: return "Sin conectar"
        case .connecting: return "Conectando…"
        case .waitingPrompt: return "Acepta la conexión en la pantalla de la TV"
        case .waitingPin: return "Escribe el PIN que aparece en la TV"
        case .connected: return "Conectado"
        case .failed(let msg): return msg
        }
    }
}

@MainActor
final class TVClient: ObservableObject {
    @Published var state: TVState = .disconnected
    @Published var volume: Int?
    @Published var muted = false
    @Published var inputs: [TVItem] = []
    @Published var apps: [TVItem] = []
    @Published var ip: String {
        didSet { UserDefaults.standard.set(ip, forKey: "tv.ip") }
    }

    var clientKey: String? {
        get { UserDefaults.standard.string(forKey: "tv.key") }
        set {
            UserDefaults.standard.set(newValue, forKey: "tv.key")
            objectWillChange.send()
        }
    }

    private let session: URLSession
    private var main: URLSessionWebSocketTask?
    private var pointer: URLSessionWebSocketTask?
    private var nextId = 0
    private var handlers: [String: ([String: Any]?, String?) -> Void] = [:]
    private var usePin = false
    private var retriedWithoutKey = false
    private var connectTimeout: Task<Void, Never>?

    init() {
        ip = UserDefaults.standard.string(forKey: "tv.ip") ?? "192.168.100.6"
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        session = URLSession(configuration: config, delegate: TVTrustDelegate(), delegateQueue: nil)
    }

    var isConnected: Bool { state == .connected }

    // MARK: Conexión

    func connect(withPin: Bool = false) {
        disconnect()
        usePin = withPin
        retriedWithoutKey = false
        if withPin { clientKey = nil }
        let host = ip.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: "wss://\(host):3001") else {
            state = .failed("La IP no es válida")
            return
        }
        state = .connecting
        let task = session.webSocketTask(with: url)
        main = task
        task.resume()
        receive(on: task)
        register()

        connectTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, !Task.isCancelled, self.state == .connecting else { return }
            self.fail("No se pudo conectar. ¿La TV está encendida y en el mismo Wi-Fi? Revisa la IP.")
        }
    }

    func disconnect() {
        connectTimeout?.cancel()
        main?.cancel(with: .goingAway, reason: nil)
        pointer?.cancel(with: .goingAway, reason: nil)
        main = nil
        pointer = nil
        handlers.removeAll()
        if state != .disconnected { state = .disconnected }
    }

    func reconnectIfNeeded() {
        switch state {
        case .connected, .connecting, .waitingPin, .waitingPrompt: return
        default: connect()
        }
    }

    private func fail(_ message: String) {
        connectTimeout?.cancel()
        main?.cancel(with: .goingAway, reason: nil)
        pointer?.cancel(with: .goingAway, reason: nil)
        main = nil
        pointer = nil
        handlers.removeAll()
        state = .failed(message)
    }

    private func register() {
        guard let url = Bundle.main.url(forResource: "pairing", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              var payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            fail("Falta el archivo de emparejamiento")
            return
        }
        if let key = clientKey, !key.isEmpty { payload["client-key"] = key }
        if usePin { payload["pairingType"] = "PIN" }
        send(["type": "register", "id": "reg0", "payload": payload])
    }

    func sendPin(_ pin: String) {
        let clean = pin.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return }
        nextId += 1
        send(["type": "request", "id": "pin\(nextId)", "uri": "ssap://pairing/setPin", "payload": ["pin": clean]])
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, task === self.main else { return }
                switch result {
                case .failure:
                    if self.state == .connected {
                        self.fail("Se cortó la conexión con la TV. Toca el punto de estado para reconectar.")
                    } else {
                        self.fail("No se pudo conectar. ¿La TV está encendida y en el mismo Wi-Fi? Revisa la IP.")
                    }
                case .success(let message):
                    switch message {
                    case .string(let text): self.handle(text)
                    case .data(let data): self.handle(String(decoding: data, as: UTF8.self))
                    @unknown default: break
                    }
                    self.receive(on: task)
                }
            }
        }
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let type = obj["type"] as? String ?? ""
        let id = obj["id"] as? String ?? ""
        let payload = obj["payload"] as? [String: Any]

        if id == "reg0" {
            if type == "response", let pairing = payload?["pairingType"] as? String {
                connectTimeout?.cancel()
                state = pairing == "PIN" ? .waitingPin : .waitingPrompt
                return
            }
            if type == "registered" {
                connectTimeout?.cancel()
                if let key = payload?["client-key"] as? String { clientKey = key }
                state = .connected
                afterPairing()
                return
            }
            if type == "error" {
                if let key = clientKey, !key.isEmpty, !retriedWithoutKey {
                    retriedWithoutKey = true
                    clientKey = nil
                    register()
                    return
                }
                fail("La TV rechazó el emparejamiento: \(obj["error"] as? String ?? "error")")
                return
            }
        }

        if id.hasPrefix("vol"), let payload { applyVolume(payload) }

        if let handler = handlers.removeValue(forKey: id) {
            handler(payload, type == "error" ? (obj["error"] as? String ?? "error") : nil)
        }
    }

    private func send(_ object: [String: Any]) {
        guard let main,
              let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        main.send(.string(text)) { _ in }
    }

    // MARK: Comandos

    func request(_ uri: String, _ payload: [String: Any] = [:],
                 completion: (([String: Any]?, String?) -> Void)? = nil) {
        guard isConnected else {
            reconnectIfNeeded()
            return
        }
        nextId += 1
        let id = "r\(nextId)"
        if let completion { handlers[id] = completion }
        send(["type": "request", "id": id, "uri": uri, "payload": payload])
    }

    private func afterPairing() {
        openPointerSocket()
        nextId += 1
        send(["type": "subscribe", "id": "vol\(nextId)", "uri": "ssap://audio/getVolume", "payload": [:]])

        request("ssap://tv/getExternalInputList") { [weak self] payload, _ in
            let devices = payload?["devices"] as? [[String: Any]] ?? []
            self?.inputs = devices.compactMap { d in
                guard let id = d["id"] as? String else { return nil }
                return TVItem(id: id, title: (d["label"] as? String) ?? id)
            }
        }
        request("ssap://com.webos.applicationManager/listLaunchPoints") { [weak self] payload, _ in
            let points = payload?["launchPoints"] as? [[String: Any]] ?? []
            let hidden = ["com.webos.app.hdmi", "com.webos.app.tvuserguide", "com.webos.app.livetv-", "com.webos.app.softwareupdate"]
            self?.apps = points.compactMap { p in
                guard let id = p["id"] as? String, let title = p["title"] as? String else { return nil }
                if hidden.contains(where: { id.hasPrefix($0) }) { return nil }
                return TVItem(id: id, title: title)
            }
        }
    }

    private func openPointerSocket() {
        request("ssap://com.webos.service.networkinput/getPointerInputSocket") { [weak self] payload, _ in
            guard let self, let path = payload?["socketPath"] as? String, let url = URL(string: path) else { return }
            let task = self.session.webSocketTask(with: url)
            self.pointer = task
            task.resume()
            self.drainPointer(task)
        }
    }

    private func drainPointer(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, task === self.pointer else { return }
                if case .failure = result {
                    self.pointer = nil
                    return
                }
                self.drainPointer(task)
            }
        }
    }

    private func sendPointer(_ text: String) {
        guard isConnected else {
            reconnectIfNeeded()
            return
        }
        guard let pointer else {
            openPointerSocket()
            return
        }
        pointer.send(.string(text)) { _ in }
    }

    func button(_ name: String) {
        sendPointer("type:button\nname:\(name)\n\n")
    }

    func move(dx: Double, dy: Double) {
        sendPointer("type:move\ndx:\(Int(dx.rounded()))\ndy:\(Int(dy.rounded()))\ndown:0\n\n")
    }

    func click() {
        sendPointer("type:click\n\n")
    }

    func toggleMute() {
        let target = !muted
        request("ssap://audio/setMute", ["mute": target]) { [weak self] _, error in
            if error == nil { self?.muted = target }
        }
    }

    func powerOff() {
        request("ssap://system/turnOff") { [weak self] _, error in
            if error == nil {
                self?.disconnect()
                self?.state = .failed("TV apagada. Para encenderla usa el botón físico de la TV.")
            }
        }
    }

    func launch(_ app: TVItem) { request("ssap://system.launcher/launch", ["id": app.id]) }
    func switchInput(_ input: TVItem) { request("ssap://tv/switchInput", ["inputId": input.id]) }

    func type(_ text: String, enter: Bool) {
        if !text.isEmpty {
            request("ssap://com.webos.service.ime/insertText", ["text": text, "replace": 0]) { [weak self] _, _ in
                if enter { self?.request("ssap://com.webos.service.ime/sendEnterKey") }
            }
        } else if enter {
            request("ssap://com.webos.service.ime/sendEnterKey")
        }
    }

    func deleteCharacter() {
        request("ssap://com.webos.service.ime/deleteCharacters", ["count": 1])
    }

    private func applyVolume(_ payload: [String: Any]) {
        let status = payload["volumeStatus"] as? [String: Any]
        if let v = (status?["volume"] ?? payload["volume"]) as? Int { volume = v }
        if let m = (status?["muteStatus"] ?? payload["muted"]) as? Bool { muted = m }
    }
}
