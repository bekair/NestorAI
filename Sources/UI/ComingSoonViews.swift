import SwiftUI

/// Tab 2 placeholder in the final visual style; real content arrives in Phase 3.
struct NotesMemoryView: View {
    var body: some View {
        ScreenScaffold {
            ScreenHeader(title: "Notes & Memory") {
                OrbView(state: .listeningForWakeWord, size: 34)
            }
            ComingSoonCard(
                systemImage: "note.text",
                title: "Voice notes, Dutch practice and past chat recall",
                detail: "Coming in Phase 3"
            )
        }
    }
}

/// Tab 3 placeholder in the final visual style; real content arrives in Phase 3.
struct SpokenRemindersView: View {
    var body: some View {
        ScreenScaffold {
            ScreenHeader(title: "Spoken Reminders", subtitle: "Synced with Apple Reminders") {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.secondaryText)
            }
            ComingSoonCard(
                systemImage: "checklist",
                title: "Apple Reminders with Turkish and English voice alerts",
                detail: "Coming in Phase 3"
            )
        }
    }
}

private struct ComingSoonCard: View {
    let systemImage: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(Color.cyan)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.primaryText)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .glassCard()
    }
}
