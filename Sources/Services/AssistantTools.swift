import Foundation

/// The actions Gemini can ask Nestor to perform: notes and reminders.
///
/// Every result is honest: when something cannot be done, the response says so with
/// `status`, `reason` and `alternative`, and Gemini passes that on to the user.
@MainActor
enum AssistantTools {
    // MARK: - Declarations

    static var declarations: [[String: Any]] {
        [
            function(
                "save_note",
                "Create a new note. Use the title the user gave; if they gave none, make a short one from the content.",
                ["title": string("Short title, one line"), "content": string("The note text, as the user dictated it")],
                required: ["title", "content"]
            ),
            function("list_notes", "List the titles of the user's notes, newest first.", [:], required: []),
            function(
                "read_note", "Get the full text of one note.",
                ["title": string("Title of the note")], required: ["title"]
            ),
            function(
                "add_to_note", "Add text to the end of an existing note.",
                ["title": string("Title of the existing note"), "content": string("Text to add")],
                required: ["title", "content"]
            ),
            function(
                "rewrite_note",
                "Replace the whole text of an existing note, to change or remove something inside it. Call read_note first and send the complete new text.",
                [
                    "title": string("Title of the existing note"),
                    "content": string("The complete new text of the note"),
                    "new_title": string("New title, only if the user asked to rename it"),
                ],
                required: ["title", "content"]
            ),
            function(
                "delete_note", "Delete a note. Only after the user confirmed which note.",
                ["title": string("Title of the note")], required: ["title"]
            ),
            function(
                "create_reminder",
                "Create a reminder in Apple Reminders. It is spoken aloud at the due time.",
                [
                    "title": string("What to be reminded of, in the user's language"),
                    "due": string("Local date and time as YYYY-MM-DDTHH:MM, or YYYY-MM-DD for a day without a time. Leave out for no date."),
                    "notes": string("Optional extra details"),
                ],
                required: ["title"]
            ),
            function("list_reminders", "List the user's open reminders, soonest first.", [:], required: []),
            function(
                "complete_reminder", "Mark a reminder as done.",
                ["title": string("Title of the reminder")], required: ["title"]
            ),
            function(
                "delete_reminder", "Delete a reminder. Only after the user confirmed which one.",
                ["title": string("Title of the reminder")], required: ["title"]
            ),
        ]
    }

    private static func function(
        _ name: String, _ description: String, _ properties: [String: Any], required: [String]
    ) -> [String: Any] {
        var declaration: [String: Any] = ["name": name, "description": description]
        if !properties.isEmpty {
            declaration["parameters"] = ["type": "OBJECT", "properties": properties, "required": required]
        }
        return declaration
    }

    private static func string(_ description: String) -> [String: Any] {
        ["type": "STRING", "description": description]
    }

    // MARK: - Running

    static func run(name: String, args: [String: Any]) async -> [String: Any] {
        func text(_ key: String) -> String {
            (args[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        switch name {
        case "save_note": return saveNote(title: text("title"), content: text("content"))
        case "list_notes": return listNotes()
        case "read_note": return withNote(text("title")) { ["status": "ok", "title": $0.title, "content": $0.text] }
        case "add_to_note": return addToNote(title: text("title"), content: text("content"))
        case "rewrite_note": return rewriteNote(title: text("title"), content: text("content"), newTitle: text("new_title"))
        case "delete_note":
            return withNote(text("title")) { note in
                let title = note.title
                let hadCopy = note.appleTitle != nil
                NoteStore.shared.delete(note)
                var result: [String: Any] = ["status": "ok", "deleted": title]
                if hadCopy {
                    result["note"] = "The copy in Apple Notes is still there; Nestor cannot delete it. Tell the user."
                }
                return result
            }
        case "create_reminder": return await createReminder(title: text("title"), due: text("due"), notes: text("notes"))
        case "list_reminders": return await reminders { try await listReminders() }
        case "complete_reminder":
            return await reminders {
                let item = try await ReminderService.shared.complete(matching: text("title"))
                return ["status": "ok", "completed": item.title]
            }
        case "delete_reminder":
            return await reminders {
                let item = try await ReminderService.shared.delete(matching: text("title"))
                return ["status": "ok", "deleted": item.title]
            }
        default:
            return unsupported("This action is not available in Nestor yet.", "Tell the user it is coming in a later version.")
        }
    }

    // MARK: - Notes

    private static func saveNote(title: String, content: String) -> [String: Any] {
        guard !content.isEmpty else { return failed("The note has no text.", "Ask the user what the note should say.") }
        let title = title.isEmpty ? String(content.prefix(40)) : title
        if NoteStore.shared.titleExists(title) {
            return [
                "status": "title_exists",
                "reason": "A note with this title already exists.",
                "alternative": "Ask the user whether to add to that note or to use another title.",
            ]
        }
        let note = NoteStore.shared.create(title: title, text: content)
        return ["status": "ok", "title": note.title, "apple_notes": appleNotesState(note)]
    }

    private static func listNotes() -> [String: Any] {
        let notes = NoteStore.shared.all()
        return [
            "status": "ok",
            "count": notes.count,
            "notes": notes.prefix(30).map { ["title": $0.title, "updated": dayAndTime($0.updatedAt)] },
        ]
    }

    private static func addToNote(title: String, content: String) -> [String: Any] {
        guard !content.isEmpty else { return failed("There is no text to add.", "Ask the user what to add.") }
        return withNote(title) { note in
            NoteStore.shared.append(content, to: note)
            return ["status": "ok", "title": note.title, "apple_notes": appleNotesState(note)]
        }
    }

    private static func rewriteNote(title: String, content: String, newTitle: String) -> [String: Any] {
        guard !content.isEmpty else { return failed("The new text is empty.", "Use delete_note to remove a note.") }
        return withNote(title) { note in
            if !newTitle.isEmpty, NoteStore.shared.titleExists(newTitle), newTitle != note.title {
                return failed("Another note already has that title.", "Ask the user for a different title.")
            }
            let hadCopy = note.appleTitle != nil
            let rewritten = NoteStore.shared.rewrite(note, text: content, title: newTitle.isEmpty ? nil : newTitle)
            var result: [String: Any] = ["status": "ok", "title": note.title]
            if note.appleTitle == nil {
                result["apple_notes"] = "not connected, saved in Nestor only"
            } else if rewritten || !hadCopy {
                result["apple_notes"] = "rewritten"
            } else {
                result["apple_notes"] = """
                The note is changed in Nestor. In Apple Notes the new version was added to the end \
                of the old note, because rewriting is switched off (Settings, Connected apps, \
                Apple Notes). Mention this briefly.
                """
            }
            return result
        }
    }

    /// Finds the note, or tells Gemini to ask which one the user means.
    private static func withNote(_ title: String, _ body: (Note) -> [String: Any]) -> [String: Any] {
        let titles = { (notes: [Note]) in notes.prefix(8).map(\.title) }
        switch NoteStore.shared.find(title) {
        case .found(let note):
            return body(note)
        case .ambiguous(let notes):
            return [
                "status": "ambiguous",
                "reason": "Several notes match.",
                "candidates": titles(notes),
                "alternative": "Ask the user which of these notes they mean.",
            ]
        case .none:
            let all = NoteStore.shared.all()
            return [
                "status": "not_found",
                "reason": all.isEmpty ? "The user has no notes yet." : "No note has that title.",
                "candidates": titles(all),
                "alternative": "Ask the user which note they mean, naming a few of these titles.",
            ]
        }
    }

    private static func appleNotesState(_ note: Note) -> String {
        note.appleTitle == nil ? "not connected, saved in Nestor only" : "also copied to Apple Notes"
    }

    // MARK: - Reminders

    private static func createReminder(title: String, due: String, notes: String) async -> [String: Any] {
        guard !title.isEmpty else { return failed("The reminder has no title.", "Ask what to be reminded of.") }
        var date: Date?
        var hasTime = false
        if !due.isEmpty {
            guard let parsed = parseDue(due) else {
                return failed("The date could not be understood.", "Ask the user for the day and time again.")
            }
            date = parsed.0
            hasTime = parsed.1
            if hasTime, parsed.0 < .now {
                return failed("That time is already in the past.", "Ask the user for a later time.")
            }
        }
        return await reminders {
            // Without a time, alert at 9:00 that day.
            let alertDate = date.map { hasTime ? $0 : Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: $0) ?? $0 }
            let item = try await ReminderService.shared.create(
                title: title, due: alertDate, hasTime: hasTime, notes: notes.isEmpty ? nil : notes
            )
            var result: [String: Any] = ["status": "ok", "title": item.title]
            if let due = item.due { result["due"] = hasTime ? dayAndTime(due) : day(due) }
            return result
        }
    }

    private static func listReminders() async throws -> [String: Any] {
        let items = try await ReminderService.shared.upcoming(limit: 20)
        return [
            "status": "ok",
            "count": items.count,
            "reminders": items.map { item -> [String: Any] in
                var entry: [String: Any] = ["title": item.title]
                if let due = item.due { entry["due"] = item.hasTime ? dayAndTime(due) : day(due) }
                return entry
            },
        ]
    }

    /// Turns EventKit failures into honest answers.
    private static func reminders(_ work: () async throws -> [String: Any]) async -> [String: Any] {
        do {
            return try await work()
        } catch ReminderService.Failure.notConnected {
            return [
                "status": "not_connected",
                "reason": "Reminders is not connected.",
                "alternative": "Tell the user to connect Reminders in the Nestor app under Settings, Connected apps.",
            ]
        } catch ReminderService.Failure.notFound {
            return [
                "status": "not_found",
                "reason": "No open reminder has that title.",
                "alternative": "Call list_reminders and ask the user which one they mean.",
            ]
        } catch ReminderService.Failure.ambiguous(let titles) {
            return [
                "status": "ambiguous",
                "reason": "Several reminders match.",
                "candidates": titles,
                "alternative": "Ask the user which of these they mean.",
            ]
        } catch {
            return failed("Apple Reminders returned an error: \(error.localizedDescription)", "Tell the user it did not work.")
        }
    }

    // MARK: - Helpers

    private static func failed(_ reason: String, _ alternative: String) -> [String: Any] {
        ["status": "failed", "reason": reason, "alternative": alternative]
    }

    private static func unsupported(_ reason: String, _ alternative: String) -> [String: Any] {
        ["status": "unsupported", "reason": reason, "alternative": alternative]
    }

    /// Accepts "YYYY-MM-DDTHH:MM" (also with seconds or a space) and "YYYY-MM-DD", local time.
    private static func parseDue(_ text: String) -> (Date, Bool)? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        let cleaned = text.replacingOccurrences(of: " ", with: "T")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: cleaned) { return (date, true) }
        }
        formatter.dateFormat = "yyyy-MM-dd"
        if let date = formatter.date(from: cleaned) { return (date, false) }
        return nil
    }

    private static func dayAndTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE d MMMM yyyy, HH:mm"
        return formatter.string(from: date)
    }

    private static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE d MMMM yyyy"
        return formatter.string(from: date)
    }
}
