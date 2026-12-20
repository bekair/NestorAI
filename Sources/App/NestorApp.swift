import SwiftData
import SwiftUI

@main
struct NestorApp: App {
    @State private var wakeWord = WakeWordService()

    init() {
        AppleNotesBridge.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(wakeWord)
                .preferredColorScheme(.dark)
                .modelContainer(NoteStore.shared.container)
        }
    }
}
