import SwiftUI

@main
struct ControlLGApp: App {
    @StateObject private var tv = TVClient()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(tv)
                .preferredColorScheme(.dark)
                .onAppear { tv.reconnectIfNeeded() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { tv.reconnectIfNeeded() }
        }
    }
}
