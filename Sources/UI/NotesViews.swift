import SwiftData
import SwiftUI

/// Tab 2: the notes Nestor keeps, newest first.
struct NotesMemoryView: View {
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]
    @State private var opened: Note?
    private var appleNotesConnected: Bool { ConnectedApps.shared.status(.appleNotes) == .connected }

    var body: some View {
        ScreenScaffold {
            ScreenHeader(title: "Notes", subtitle: subtitle) {
                if !notes.isEmpty {
                    ShareLink(item: NoteStore.shared.exportText(notes)) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.title3)
                            .foregroundStyle(Theme.primaryText)
                            .padding(10)
                            .glassSurface(in: Circle(), interactive: true)
                    }
                    .accessibilityLabel("Export all notes")
                }
            }

            if AppleNotesBridge.shared.droppedCount > 0 {
                Label(
                    "Some changes could not be copied to Apple Notes. Check the connection in Settings.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(Color.orange)
            }

            if notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("No notes yet", systemImage: "note.text")
                        .font(.headline)
                        .foregroundStyle(Theme.primaryText)
                    Text("Say \u{201C}Hey Bro, take a note\u{201D} and dictate it. You can give it a title, add to it later, or ask Nestor to read it back.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard()
            }

            ForEach(notes) { note in
                Button { opened = note } label: { NoteRow(note: note) }
                    .buttonStyle(.plain)
            }
        }
        .sheet(item: $opened) { NoteDetailSheet(note: $0) }
    }

    private var subtitle: String {
        appleNotesConnected ? "Also copied to Apple Notes" : "Kept in Nestor. Connect Apple Notes in Settings to copy them."
    }
}

private struct NoteRow: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(note.title)
                    .font(.headline)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(note.updatedAt.formatted(.relative(presentation: .named)))
                    .font(.caption)
                    .foregroundStyle(Theme.tertiaryText)
            }
            if !note.text.isEmpty {
                Text(note.text)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassCard()
        .contentShape(Rectangle())
    }
}

private struct NoteDetailSheet: View {
    let note: Note
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        ScreenScaffold {
            HStack {
                Button("Done") { dismiss() }
                    .buttonStyle(GlassPillButtonStyle())
                Spacer()
                ShareLink(item: NoteStore.shared.exportText([note])) {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(GlassPillButtonStyle())
            }

            Text(note.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.primaryText)
            Text("Changed \(note.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(Theme.tertiaryText)

            Text(note.text)
                .font(.body)
                .foregroundStyle(Theme.primaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard()

            Button("Delete note", role: .destructive) { confirmDelete = true }
                .buttonStyle(GlassPillButtonStyle())
            if note.appleTitle != nil {
                Text("Deleting here does not delete the copy in Apple Notes.")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .confirmationDialog("Delete this note?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                dismiss()
                // After the sheet is gone, so it never shows a deleted note.
                let note = note
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NoteStore.shared.delete(note) }
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }
}

/// Tab 3: open reminders from Apple Reminders.
struct SpokenRemindersView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var items: [ReminderService.Item] = []
    @State private var loaded = false
    private var status: ConnectionStatus { ConnectedApps.shared.status(.reminders) }

    var body: some View {
        ScreenScaffold {
            ScreenHeader(title: "Spoken Reminders", subtitle: "Synced with Apple Reminders") {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.secondaryText)
            }

            if status != .connected {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Reminders is not connected", systemImage: "checklist")
                        .font(.headline)
                        .foregroundStyle(Theme.primaryText)
                    Text(status == .denied
                         ? "Access is off. Turn it on in iPhone Settings \u{203A} Nestor AI \u{203A} Reminders."
                         : "Connect it so Nestor can create reminders and speak them aloud when they are due.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                    if let problem = ConnectedApps.shared.connectProblems[.reminders] {
                        Text(problem).font(.caption.monospaced()).foregroundStyle(Color.orange)
                    }
                    if status == .notConnected {
                        Button("Connect") {
                            Task {
                                await ConnectedApps.shared.connect(.reminders)
                                await reload()
                            }
                        }
                        .buttonStyle(GlassPillButtonStyle(prominent: true))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard()
            } else if loaded, items.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("No open reminders", systemImage: "checkmark.circle")
                        .font(.headline)
                        .foregroundStyle(Theme.primaryText)
                    Text("Say \u{201C}Hey Bro, remind me tomorrow at nine to call the dentist\u{201D}.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard()
            }

            ForEach(items) { item in
                HStack(spacing: 12) {
                    Button {
                        try? ReminderService.shared.complete(id: item.id)
                        withAnimation { items.removeAll { $0.id == item.id } }
                    } label: {
                        Image(systemName: "circle")
                            .font(.title3)
                            .foregroundStyle(Color.cyan)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mark as done")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).foregroundStyle(Theme.primaryText)
                        if let due = item.due {
                            Text(item.hasTime
                                 ? due.formatted(date: .abbreviated, time: .shortened)
                                 : due.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption)
                                .foregroundStyle(due < .now ? Color.orange : Theme.secondaryText)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .glassCard()
            }
        }
        .task { await reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await reload() } }
        }
    }

    private func reload() async {
        ConnectedApps.shared.refresh()
        items = (try? await ReminderService.shared.upcoming()) ?? []
        loaded = true
    }
}
