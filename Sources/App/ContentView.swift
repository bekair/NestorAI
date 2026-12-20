import SwiftUI

struct ContentView: View {
    @Environment(WakeWordService.self) private var wakeWord
    @AppStorage(StorageKeys.wakeWordEnabled) private var wakeWordEnabled = false
    @AppStorage(StorageKeys.assistantLanguage) private var language: AssistantLanguage = .auto
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            Tab("Assistant", systemImage: "play.circle.fill") {
                AssistantView()
            }
            Tab("Notes", systemImage: "doc.text") {
                NotesMemoryView()
            }
            Tab("Reminders", systemImage: "list.bullet") {
                SpokenRemindersView()
            }
            Tab("Settings", systemImage: "gearshape") {
                SettingsView()
            }
        }
        .tint(Color.cyan)
        // Location permission is asked once, on first launch (iOS never asks twice).
        .task { LocationService.shared.requestPermissionIfNeeded() }
        // The toggle (Settings or orb tap) is the single source of truth for listening.
        .task(id: wakeWordEnabled) {
            if wakeWordEnabled {
                await wakeWord.start()
                // If the mic could not start (permission, missing model), flip the switch back.
                if wakeWord.state == .sleeping { wakeWordEnabled = false }
            } else {
                wakeWord.stop()
            }
        }
        // Live Activities can only start in the foreground, so (re)start it whenever we return.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                wakeWord.refreshLiveActivity()
                AppleNotesBridge.shared.pump()
                LocationService.shared.refresh()
                Task { await WeatherProvider.shared.refresh() }
            }
        }
        .onChange(of: language) { _, _ in wakeWord.refreshLiveActivity() }
    }
}
