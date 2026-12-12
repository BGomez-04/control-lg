import SwiftUI
import UIKit

private let lgRed = Color(red: 0.78, green: 0.06, blue: 0.31)
private let card = Color(white: 0.11)
private let key = Color(white: 0.17)

private func tap() {
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
}

struct KeyStyle: ButtonStyle {
    var fill: Color = key
    var radius: CGFloat = 14
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(fill.opacity(configuration.isPressed ? 0.7 : 1))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .foregroundStyle(.white)
    }
}

struct ContentView: View {
    @EnvironmentObject var tv: TVClient
    @State private var showSettings = false
    @State private var text = ""
    @State private var showMore = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                dpad
                rockers
                mediaAndLists
                trackpad
                more
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
        .background(Color(white: 0.07).ignoresSafeArea())
        .sheet(isPresented: $showSettings) {
            SettingsView().environmentObject(tv)
        }
        .onChange(of: tv.state) { state in
            if state == .waitingPin { showSettings = true }
            if state == .connected { showSettings = false }
        }
    }

    // MARK: Encabezado

    private var statusColor: Color {
        switch tv.state {
        case .connected: return .green
        case .connecting, .waitingPin, .waitingPrompt: return .orange
        default: return .gray
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button { tap(); tv.connect() } label: {
                    Circle().fill(statusColor).frame(width: 12, height: 12)
                        .frame(width: 32, height: 44)
                }
                .accessibilityLabel("Reconectar")
                Text("Control LG").font(.system(size: 24, weight: .bold))
                Spacer()
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape").font(.system(size: 18, weight: .semibold))
                        .frame(width: 44, height: 44).background(key).clipShape(Circle())
                }
                .foregroundStyle(.white)
                .accessibilityLabel("Ajustes de conexión")
                Button { tap(); tv.powerOff() } label: {
                    Image(systemName: "power").font(.system(size: 18, weight: .bold))
                        .frame(width: 44, height: 44).background(lgRed).clipShape(Circle())
                }
                .foregroundStyle(.white)
                .accessibilityLabel("Apagar TV")
            }
            Text(tv.state == .connected ? "Conectado a \(tv.ip)" : tv.state.text)
                .font(.footnote).foregroundStyle(.secondary)
                .padding(.leading, 4)
        }
        .padding(.top, 6)
    }

    // MARK: Cruceta

    private func b(_ name: String) { tap(); tv.button(name) }

    private var dpad: some View {
        VStack(spacing: 12) {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Color.clear.frame(height: 1)
                    arrow("chevron.up", "UP", "Arriba")
                    Color.clear.frame(height: 1)
                }
                GridRow {
                    arrow("chevron.left", "LEFT", "Izquierda")
                    Button("OK") { b("ENTER") }
                        .font(.system(size: 20, weight: .bold))
                        .buttonStyle(KeyStyle(fill: lgRed, radius: 40))
                        .frame(height: 72)
                    arrow("chevron.right", "RIGHT", "Derecha")
                }
                GridRow {
                    Color.clear.frame(height: 1)
                    arrow("chevron.down", "DOWN", "Abajo")
                    Color.clear.frame(height: 1)
                }
            }
            .frame(maxWidth: 300)

            HStack(spacing: 10) {
                navKey("arrow.uturn.backward", "Atrás", "BACK")
                navKey("house", "Inicio", "HOME")
                navKey("line.3.horizontal", "Ajustes", "MENU")
                navKey("xmark", "Salir", "EXIT")
            }
        }
        .padding(14)
        .background(card)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func arrow(_ icon: String, _ name: String, _ label: String) -> some View {
        Button { b(name) } label: {
            Image(systemName: icon).font(.system(size: 22, weight: .semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(KeyStyle(radius: 18))
        .frame(height: 72)
        .accessibilityLabel(label)
    }

    private func navKey(_ icon: String, _ title: String, _ name: String) -> some View {
        Button { b(name) } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(title).font(.system(size: 13))
            }
            .padding(.vertical, 8)
        }
        .buttonStyle(KeyStyle())
    }

    // MARK: Volumen y canales

    private var rockers: some View {
        HStack(spacing: 10) {
            rocker(title: "VOL" + (tv.volume.map { " \($0)" } ?? ""),
                   up: { tv.request("ssap://audio/volumeUp") },
                   down: { tv.request("ssap://audio/volumeDown") },
                   upIcon: "plus", downIcon: "minus")
            Button { tap(); tv.toggleMute() } label: {
                Image(systemName: tv.muted ? "speaker.slash.fill" : "speaker.slash")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(maxHeight: .infinity)
            }
            .buttonStyle(KeyStyle(fill: tv.muted ? lgRed : key, radius: 18))
            .frame(width: 70)
            .accessibilityLabel("Silenciar")
            rocker(title: "CH",
                   up: { tv.request("ssap://tv/channelUp") },
                   down: { tv.request("ssap://tv/channelDown") },
                   upIcon: "chevron.up", downIcon: "chevron.down")
        }
        .frame(height: 150)
        .padding(14)
        .background(card)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func rocker(title: String, up: @escaping () -> Void, down: @escaping () -> Void,
                        upIcon: String, downIcon: String) -> some View {
        VStack(spacing: 0) {
            Button { tap(); up() } label: {
                Image(systemName: upIcon).font(.system(size: 22, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Text(title).font(.caption).foregroundStyle(.secondary)
            Button { tap(); down() } label: {
                Image(systemName: downIcon).font(.system(size: 22, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 4)
        .background(key)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: Multimedia, entradas y apps

    private var mediaAndLists: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                media("backward.fill", "ssap://media.controls/rewind")
                media("play.fill", "ssap://media.controls/play")
                media("pause.fill", "ssap://media.controls/pause")
                media("stop.fill", "ssap://media.controls/stop")
                media("forward.fill", "ssap://media.controls/fastForward")
            }
            section("Entradas")
            chips(tv.inputs, empty: "Conéctate para ver HDMI y otras entradas") { tv.switchInput($0) }
            section("Apps")
            chips(tv.apps, empty: "Conéctate para ver tus apps") { tv.launch($0) }
        }
        .padding(14)
        .background(card)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func media(_ icon: String, _ uri: String) -> some View {
        Button { tap(); tv.request(uri) } label: {
            Image(systemName: icon).font(.system(size: 17))
        }
        .buttonStyle(KeyStyle())
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func chips(_ items: [TVItem], empty: String, action: @escaping (TVItem) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if items.isEmpty {
                    Text(empty).font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 12)
                }
                ForEach(items) { item in
                    Button { tap(); action(item) } label: {
                        Text(item.title).font(.subheadline).lineLimit(1).padding(.horizontal, 16)
                    }
                    .buttonStyle(KeyStyle())
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
    }

    // MARK: Panel táctil y teclado

    private var trackpad: some View {
        VStack(alignment: .leading, spacing: 10) {
            section("Panel táctil: desliza para mover el puntero, toca para hacer clic")
            TrackpadView(onMove: { tv.move(dx: $0, dy: $1) }, onClick: { tap(); tv.click() })
                .frame(height: 190)
            HStack(spacing: 8) {
                TextField("Escribir en la TV", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit { tv.type(text, enter: true); text = "" }
                    .padding(12)
                    .background(key)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button { tap(); tv.deleteCharacter() } label: { Image(systemName: "delete.left") }
                    .buttonStyle(KeyStyle()).frame(width: 52)
                    .accessibilityLabel("Borrar")
                Button { tap(); tv.type(text, enter: true); text = "" } label: { Image(systemName: "return") }
                    .buttonStyle(KeyStyle()).frame(width: 52)
                    .accessibilityLabel("Enviar")
            }
        }
        .padding(14)
        .background(card)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: Más botones

    private var more: some View {
        DisclosureGroup(isExpanded: $showMore) {
            VStack(spacing: 10) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9"], id: \.self) { n in
                        Button(n) { b(n) }.buttonStyle(KeyStyle())
                    }
                    Button("Lista") { b("LIST") }.buttonStyle(KeyStyle())
                    Button("0") { b("0") }.buttonStyle(KeyStyle())
                    Button("OK") { b("ENTER") }.buttonStyle(KeyStyle())
                }
                HStack(spacing: 10) {
                    Button("") { b("RED") }.buttonStyle(KeyStyle(fill: Color(red: 0.7, green: 0.15, blue: 0.18)))
                    Button("") { b("GREEN") }.buttonStyle(KeyStyle(fill: Color(red: 0.18, green: 0.54, blue: 0.24)))
                    Button("") { b("YELLOW") }.buttonStyle(KeyStyle(fill: Color(red: 0.72, green: 0.58, blue: 0.16)))
                    Button("") { b("BLUE") }.buttonStyle(KeyStyle(fill: Color(red: 0.17, green: 0.33, blue: 0.66)))
                }
                HStack(spacing: 10) {
                    Button("Info") { b("INFO") }.buttonStyle(KeyStyle())
                    Button("Menú rápido") { b("QMENU") }.buttonStyle(KeyStyle())
                    Button("Guía") { b("DASH") }.buttonStyle(KeyStyle())
                }
            }
            .padding(.top, 12)
        } label: {
            Text("Números y más botones").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        }
        .tint(.secondary)
        .padding(14)
        .background(card)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct TrackpadView: View {
    var onMove: (Double, Double) -> Void
    var onClick: () -> Void
    @State private var last: CGSize = .zero
    @State private var travelled: Double = 0

    var body: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(key)
            .overlay(Text("Desliza un dedo aquí").font(.subheadline).foregroundStyle(.secondary))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let dx = value.translation.width - last.width
                        let dy = value.translation.height - last.height
                        last = value.translation
                        travelled += abs(dx) + abs(dy)
                        if dx != 0 || dy != 0 { onMove(dx * 1.6, dy * 1.6) }
                    }
                    .onEnded { _ in
                        if travelled < 8 { onClick() }
                        last = .zero
                        travelled = 0
                    }
            )
    }
}

struct SettingsView: View {
    @EnvironmentObject var tv: TVClient
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("192.168.100.6", text: $tv.ip)
                        .keyboardType(.decimalPad)
                        .autocorrectionDisabled()
                } header: { Text("IP de la TV") } footer: {
                    Text("Si el router le cambia la IP a la TV, actualízala aquí.")
                }

                Section {
                    Text(tv.state == .connected ? "Conectado a \(tv.ip)" : tv.state.text)
                        .foregroundStyle(.secondary)
                    Button("Conectar") { tv.connect() }
                    Button("Emparejar con PIN") { pin = ""; tv.connect(withPin: true) }
                } header: { Text("Conexión") } footer: {
                    Text("La primera vez la TV pide aceptar la conexión. Si no tienes control, usa «Emparejar con PIN», o conecta un mouse o teclado USB a la TV y acepta con él.")
                }

                if tv.state == .waitingPin {
                    Section("PIN que aparece en la TV") {
                        TextField("PIN", text: $pin).keyboardType(.numberPad)
                        Button("Enviar PIN") { tv.sendPin(pin) }
                    }
                }

                Section {
                    Text(tv.clientKey ?? "Aún no emparejado")
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if tv.clientKey != nil {
                        Button("Olvidar emparejamiento", role: .destructive) {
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
        }
    }
}
