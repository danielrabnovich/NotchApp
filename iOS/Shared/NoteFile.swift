import Foundation
import NotchSync

/// The note on disk, in the App Group, so the share sheet can add to it ("Add to Note").
enum NoteFile {
    static var url: URL { AppGroup.folder.appending(path: "note.json") }

    static func read() -> SyncNote? {
        var note: SyncNote?
        SharedFile.coordinate(url, writing: false) { url in note = decode(url) }
        return note
    }

    static func write(_ note: SyncNote) {
        SharedFile.coordinate(url, writing: true) { url in encode(note, to: url) }
    }

    /// Adds a line (or a paragraph) at the end.
    static func append(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        SharedFile.coordinate(url, writing: true) { url in
            var note = decode(url) ?? SyncNote(text: "", modified: .distantPast)
            let trimmed = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            note.text = trimmed.isEmpty ? text : trimmed + "\n" + text
            note.modified = Date()
            encode(note, to: url)
        }
    }

    private static func decode(_ url: URL) -> SyncNote? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SyncNote.self, from: $0) }
    }

    private static func encode(_ note: SyncNote, to url: URL) {
        if let data = try? JSONEncoder().encode(note) {
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}

/// Coordinated access to a file the app and its extensions share (separate processes).
enum SharedFile {
    static func coordinate(_ url: URL, writing: Bool, _ body: (URL) -> Void) {
        let coordinator = NSFileCoordinator()
        var error: NSError?
        if writing {
            coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &error, byAccessor: body)
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &error, byAccessor: body)
        }
        if let error { print("NotchApp: \(url.lastPathComponent): \(error.localizedDescription)") }
    }
}
