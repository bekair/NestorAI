import Foundation
import SwiftData

/// Nestor's notes (SwiftData), with every change mirrored to Apple Notes when connected.
@MainActor
final class NoteStore {
    static let shared = NoteStore()

    let container: ModelContainer
    private var context: ModelContext { container.mainContext }

    enum Lookup {
        case found(Note)
        case none
        case ambiguous([Note])
    }

    private init() {
        do {
            container = try ModelContainer(for: Note.self)
        } catch {
            // A broken store must never stop the assistant from starting.
            let memory = ModelConfiguration(isStoredInMemoryOnly: true)
            container = try! ModelContainer(for: Note.self, configurations: memory)
        }
    }

    // MARK: - Reading

    func all() -> [Note] {
        let descriptor = FetchDescriptor<Note>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Exact title first (ignoring case and accents), then titles containing the words.
    func find(_ title: String) -> Lookup {
        let wanted = Self.normalize(title)
        guard !wanted.isEmpty else { return .none }
        let notes = all()
        if let exact = notes.first(where: { Self.normalize($0.title) == wanted }) { return .found(exact) }
        let partial = notes.filter {
            let name = Self.normalize($0.title)
            return name.contains(wanted) || wanted.contains(name)
        }
        switch partial.count {
        case 0: return .none
        case 1: return .found(partial[0])
        default: return .ambiguous(partial)
        }
    }

    func titleExists(_ title: String) -> Bool {
        let wanted = Self.normalize(title)
        return all().contains { Self.normalize($0.title) == wanted }
    }

    // MARK: - Writing

    @discardableResult
    func create(title: String, text: String) -> Note {
        let note = Note(title: Self.oneLine(title), text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        context.insert(note)
        if appleNotesConnected {
            note.appleTitle = note.title
            AppleNotesBridge.shared.enqueue(text: Self.appleText(note))
        }
        save()
        return note
    }

    func append(_ addition: String, to note: Note) {
        let addition = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        note.text = note.text.isEmpty ? addition : note.text + "\n" + addition
        note.updatedAt = .now
        if appleNotesConnected {
            if let appleTitle = note.appleTitle {
                AppleNotesBridge.shared.enqueue(text: addition, target: appleTitle)
            } else {
                // Written before Apple Notes was connected: copy the whole note now.
                note.appleTitle = note.title
                AppleNotesBridge.shared.enqueue(text: Self.appleText(note))
            }
        }
        save()
    }

    /// Replaces the text (and optionally the title). Returns whether the Apple Notes copy
    /// was really rewritten; otherwise the new version was added to the end of it.
    @discardableResult
    func rewrite(_ note: Note, text: String, title: String? = nil) -> Bool {
        note.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let title, !Self.oneLine(title).isEmpty { note.title = Self.oneLine(title) }
        note.updatedAt = .now
        var rewritten = false
        if appleNotesConnected {
            let bridge = AppleNotesBridge.shared
            if bridge.allowRewrite || note.appleTitle == nil {
                bridge.enqueue(text: Self.appleText(note), replaceTarget: note.appleTitle)
                note.appleTitle = note.title
                rewritten = true
            } else if let appleTitle = note.appleTitle {
                let stamp = Date.now.formatted(date: .abbreviated, time: .shortened)
                bridge.enqueue(text: "\u{2014} \(stamp) \u{2014}\n\(note.text)", target: appleTitle)
            }
        }
        save()
        return rewritten
    }

    func delete(_ note: Note) {
        context.delete(note)
        save()
    }

    // MARK: - Export

    func exportText(_ notes: [Note]) -> String {
        notes.map { note in
            "\(note.title)\n\(note.updatedAt.formatted(date: .abbreviated, time: .shortened))\n\n\(note.text)"
        }.joined(separator: "\n\n\u{2014}\u{2014}\u{2014}\n\n")
    }

    // MARK: - Private

    private var appleNotesConnected: Bool { ConnectedApps.shared.status(.appleNotes) == .connected }

    private func save() { try? context.save() }

    /// Apple Notes uses the first line as the note's name.
    private static func appleText(_ note: Note) -> String { "\(note.title)\n\(note.text)" }

    private static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func normalize(_ text: String) -> String {
        oneLine(text).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
