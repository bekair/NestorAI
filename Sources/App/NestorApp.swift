import SwiftUI

@main
struct NestorApp: App {
    @State private var wakeWord = WakeWordService()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(wakeWord)
                .preferredColorScheme(.dark)
        }
    }
}
