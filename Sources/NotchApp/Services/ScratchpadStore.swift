import Foundation
import NotchSync

/// A single free-form note, saved to Application Support shortly after each edit. Syncs with the
/// iPhone app's Note.
@MainActor
final class ScratchpadStore: ObservableObject {
    static let shared = ScratchpadStore()

    @Published var text = "" {
        didSet {
            guard !applyingSync, text != oldValue else { return }
            modified = Date()
            scheduleSave()
        }
    }
    private var saveWork: DispatchWorkItem?
    private var loaded = false
    private var applyingSync = false
    /// When the text last changed, here or on the iPhone (the newer side wins a conflict, and the
    /// older text is kept below it).
    private var modified: Date? {
        get { UserDefaults.standard.object(forKey: "scratchpadModified") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "scratchpadModified") }
    }

    private var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchApp", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("scratchpad.txt")
    }

    func load() {
        applyingSync = true
        var encoding = String.Encoding.utf8
        if let saved = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, usedEncoding: &encoding)) {
            text = saved
            loaded = true
        } else if FileManager.default.fileExists(atPath: url.path) {
            // Typing would replace what's there: it's kept beside the new note, or nothing is saved.
            let kept = SavedData.setAside(url)
            loaded = kept != nil
            SavedData.tell("Your note couldn't be read", kept: kept)
        } else {
            loaded = true
        }
        applyingSync = false
    }

    private func scheduleSave() {
        guard loaded else { return }
        saveWork?.cancel()
        let snapshot = text
        let target = url
        let work = DispatchWorkItem {
            try? snapshot.write(to: target, atomically: true, encoding: .utf8)
            DispatchQueue.main.async { MacSync.shared.changed([SyncItemID(.note, SyncNote.scratchpad)]) }
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // MARK: - Sync

    /// The note as sync sees it; nil while it has never had any text (nothing to send).
    var synced: SyncNote? {
        guard loaded, modified != nil || !text.isEmpty else { return nil }
        let date = modified ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        return SyncNote(text: text, modified: date)
    }

    /// The iPhone's text (already merged with anything typed here): shown and saved, not sent back.
    func applyFromSync(_ note: SyncNote) {
        guard loaded else { return }
        saveWork?.cancel()
        applyingSync = true
        text = note.text
        applyingSync = false
        modified = note.modified
        try? note.text.write(to: url, atomically: true, encoding: .utf8)
    }
}
