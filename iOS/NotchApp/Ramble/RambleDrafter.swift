import Foundation
import FoundationModels
import NotchSync

/// A task drafted from a ramble, before you accept it.
struct Draft: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var due: Date?
    var keep = true
}

/// Turns a ramble into tasks (and a note for the rest), with Apple's on-device model where the
/// iPhone has Apple Intelligence: nothing said leaves the phone. Without it, sentences become tasks.
enum RambleDrafter {
    @Generable
    struct Drafts {
        @Guide(description: "Each thing the person needs to do, in the order they said them. Leave out feelings and context.")
        var tasks: [DraftTask]
        @Guide(description: "Anything worth keeping that isn't a task (ideas, facts, context), in a few short lines, or empty.")
        var note: String
    }

    @Generable
    struct DraftTask {
        @Guide(description: "A short imperative title in the person's own words, under 60 characters, like 'Email Dana the deck'.")
        var title: String
        @Guide(description: "When it's due as they said it, like 'tomorrow 5pm' or 'Friday', or empty when they gave no time.")
        var when: String
    }

    static var modelAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static func drafts(from ramble: String) async -> (tasks: [Draft], note: String) {
        let text = ramble.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ([], "") }
        if modelAvailable {
            do {
                let session = LanguageModelSession(instructions: """
                    You turn someone's spoken ramble into a to-do list for today. Keep their words; \
                    don't invent tasks they didn't mention, and don't add advice.
                    """)
                let response = try await session.respond(to: text, generating: Drafts.self)
                let tasks = response.content.tasks.compactMap { item -> Draft? in
                    let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { return nil }
                    let due = item.when.isEmpty ? nil : DueDates.extract(from: "x " + item.when).due
                    return Draft(title: title, due: due ?? DueDates.extract(from: title).due)
                }
                if !tasks.isEmpty { return (tasks, response.content.note) }
            } catch {
                // Guardrails or a busy model: fall through to the plain split.
            }
        }
        return (split(text), "")
    }

    /// Sentences (and "and then"s) as tasks, due dates read the usual way.
    static func split(_ text: String) -> [Draft] {
        let pieces = text
            .replacingOccurrences(of: " and then ", with: ". ")
            .components(separatedBy: CharacterSet(charactersIn: ".!?\n;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.split(separator: " ").count >= 2 }
        return pieces.map { piece in
            let (title, due) = DueDates.extract(from: piece)
            return Draft(title: title, due: due)
        }
    }
}
