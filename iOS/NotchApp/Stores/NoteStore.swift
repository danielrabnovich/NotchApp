import Foundation
import NotchSync
import Observation

/// The note from the notch's Notes page (the Mac calls it the scratchpad). Kept in the App Group,
/// where the share sheet can add to it.
@MainActor @Observable
final class NoteStore {
    private(set) var note: SyncNote
    @ObservationIgnored var onChange: (SyncItemID) -> Void = { _ in }
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    init() {
        note = NoteFile.read() ?? SyncNote(text: "", modified: .distantPast)
    }

    /// Typing: saved and sent shortly after the last key, not on every one.
    var text: String {
        get { note.text }
        set {
            guard newValue != note.text else { return }
            note.text = newValue
            note.modified = Date()
            pendingSave?.cancel()
            pendingSave = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
                self?.saveNow()
            }
        }
    }

    func saveNow() {
        guard pendingSave != nil else { return }
        pendingSave?.cancel()
        pendingSave = nil
        NoteFile.write(note)
        onChange(SyncItemID(.note, note.id))
    }

    /// The share sheet added to the note while the app wasn't looking: take it, and send it.
    func reconcile() {
        #if DEBUG
        if Demo.isOn { return }
        #endif
        guard pendingSave == nil, let onDisk = NoteFile.read(), onDisk.modified > note.modified else { return }
        note = onDisk
        onChange(SyncItemID(.note, note.id))
    }

    /// From another device. Anything typed here and not yet saved was already merged into it.
    func store(_ note: SyncNote) {
        pendingSave?.cancel()
        pendingSave = nil
        self.note = note
        NoteFile.write(note)
    }

    /// What sync should compare against: what's on screen, typed-but-unsaved included.
    var current: SyncNote? { note.modified == .distantPast ? nil : note }

    #if DEBUG
    func showDemo(_ text: String) { note = SyncNote(text: text, modified: Date()) }
    #endif
}
