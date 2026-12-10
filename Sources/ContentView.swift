import SwiftUI

enum AssistantLanguage: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case turkish = "TR"
    case english = "EN"
    var id: String { rawValue }
}

struct ContentView: View {
    @AppStorage("assistantLanguage") private var selectedLanguage: AssistantLanguage = .auto
    @State private var isListening = false

    var body: some View {
        TabView {
            AssistantTabView(selectedLanguage: $selectedLanguage, isListening: $isListening)
                .tabItem { Label("Assistant", systemImage: "waveform.circle.fill") }

            PlaceholderTabView(title: "Notes & Memory", subtitle: "Voice notes, Dutch practice, and past chat recall")
                .tabItem { Label("Notes", systemImage: "note.text") }

            PlaceholderTabView(title: "Spoken Reminders", subtitle: "Synced with Apple Reminders + TR/EN voice alerts")
                .tabItem { Label("Reminders", systemImage: "checklist") }

            PlaceholderTabView(title: "Settings", subtitle: "Background 'Hey Bro' listener, Google & ChatGPT Bridge")
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

struct AssistantTabView: View {
    @Binding var selectedLanguage: AssistantLanguage
    @Binding var isListening: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.06, green: 0.09, blue: 0.14), Color(red: 0.07, green: 0.17, blue: 0.22)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 28) {
                Picker("Language", selection: $selectedLanguage) {
                    ForEach(AssistantLanguage.allCases) { lang in
                        Text(lang.rawValue).tag(lang)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 48)
                .padding(.top, 16)

                Spacer()

                Button {
                    isListening.toggle()
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [.cyan.opacity(0.45), .indigo.opacity(0.25), .clear],
                                    center: .center,
                                    startRadius: 10,
                                    endRadius: 95
                                )
                            )
                            .frame(width: 190, height: 190)

                        Image(systemName: isListening ? "waveform" : "mic.fill")
                            .font(.system(size: 44, weight: .medium))
                            .foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)

                Text(isListening ? "Listening for \"Hey Bro\"..." : "Tap Orb or Say \"Hey Bro\"")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.85))

                Spacer()
            }
        }
    }
}

struct PlaceholderTabView: View {
    let title: String
    let subtitle: String

    var body: some View {
        ZStack {
            Color(red: 0.06, green: 0.09, blue: 0.14).ignoresSafeArea()
            VStack(spacing: 8) {
                Text(title).font(.title2.bold()).foregroundStyle(.white)
                Text(subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
            }
            .padding()
        }
    }
}
