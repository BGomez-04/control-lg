import SwiftUI

@MainActor
final class TVScanner: ObservableObject {
    @Published var results: [DiscoveredTV] = []
    @Published var scanning = false
    @Published var progress: Double = 0
    @Published var finishedOnce = false

    func scan() {
        guard !scanning else { return }
        scanning = true
        progress = 0
        Task {
            let found = await Discovery.scan { [weak self] p in self?.progress = p }
            self.results = found
            self.scanning = false
            self.finishedOnce = true
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var tv: TVClient
    @Environment(\.dismiss) private var dismiss
    @StateObject private var scanner = TVScanner()
    @State private var pin = ""
    @State private var manualIP = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tv.displayName).font(.headline)
                        if let model = tv.tvModel, model != tv.displayName {
                            Text(model).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text("IP \(tv.ip)").font(.footnote).foregroundStyle(.secondary)
                    }
                    Text(tv.state == .connected ? "Conectado" : tv.state.text)
                        .foregroundStyle(.secondary)
                    Button("Conectar") { tv.connect() }
                    Button("Emparejar con PIN") { pin = ""; tv.connect(withPin: true) }
                } header: { Text("TV actual") } footer: {
                    Text("La primera vez cada TV pide aceptar la conexión. Si no tienes control, usa «Emparejar con PIN», o conecta un mouse o teclado USB a la TV y acepta con él.")
                }

                if tv.state == .waitingPin {
                    Section("PIN que aparece en la TV") {
                        TextField("PIN", text: $pin).keyboardType(.numberPad)
                        Button("Enviar PIN") { tv.sendPin(pin) }
                    }
                }

                Section {
                    Button {
                        scanner.scan()
                    } label: {
                        HStack {
                            Label(scanner.scanning ? "Buscando…" : "Buscar TVs en la red", systemImage: "magnifyingglass")
                            Spacer()
                            if scanner.scanning { ProgressView() }
                        }
                    }
                    .disabled(scanner.scanning)

                    if scanner.scanning {
                        ProgressView(value: scanner.progress)
                    }

                    ForEach(scanner.results) { found in
                        Button {
                            tv.select(found)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "tv").font(.title3).foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(found.title).foregroundStyle(.primary)
                                    if let model = found.model, model != found.title {
                                        Text(model).font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Text("IP \(found.ip)").font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isCurrent(found) {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }

                    if scanner.finishedOnce && !scanner.scanning && scanner.results.isEmpty {
                        Text("No encontré TVs LG. Revisa que estén encendidas y en el mismo Wi-Fi que el iPhone.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } header: { Text("Buscar TVs") } footer: {
                    Text("Elige tu TV de la lista. Si después le cambia la IP, la app la vuelve a encontrar sola.")
                }

                Section {
                    TextField("192.168.100.6", text: $manualIP)
                        .keyboardType(.decimalPad)
                        .autocorrectionDisabled()
                    Button("Usar esta IP") { tv.useManualIP(manualIP) }
                        .disabled(manualIP.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: { Text("Escribir la IP a mano") }

                Section {
                    Text(tv.clientKey ?? "Esta TV aún no está emparejada")
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if tv.clientKey != nil {
                        Button("Olvidar emparejamiento de esta TV", role: .destructive) {
                            tv.clientKey = nil
                            tv.disconnect()
                        }
                    }
                } header: { Text("Clave guardada") }
            }
            .navigationTitle("Conexión")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
            .onAppear { manualIP = tv.ip }
        }
    }

    private func isCurrent(_ found: DiscoveredTV) -> Bool {
        if let uuid = tv.tvUUID, let other = found.uuid { return uuid == other }
        return found.ip == tv.ip
    }
}
