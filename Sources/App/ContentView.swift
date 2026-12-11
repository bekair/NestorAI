import SwiftUI

struct ContentView: View {
    @Environment(WakeWordService.self) private var wakeWord
    @AppStorage(StorageKeys.wakeWordEnabled) private var wakeWordEnabled = false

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
    }
}
