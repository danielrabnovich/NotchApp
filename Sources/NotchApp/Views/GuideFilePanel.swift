import AppKit
import SwiftUI

/// The file changes Guide proposed, old → new, hanging under Guide's strip until they're OK'd or
/// cancelled. Nothing on disk changes before the OK. Once done, it shows what happened, with Undo
/// and Show in Finder, for a little while.
///
/// It doesn't take the keyboard or the app in front out of the front: the buttons are clicked.
@MainActor
final class GuideFilePanel {
    static let shared = GuideFilePanel()
    private var panel: NSPanel?
    private var closeWork: DispatchWorkItem?

    var isOpen: Bool { panel != nil }

    func show(_ job: GuideFileJob) {
        close()
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.hasNotch }) ?? NSScreen.screens.first(where: { NSPointInRect(mouse, $0.frame) }) ?? NSScreen.main
        else { return }
        let width = max(ActivityCenter.bannerWidth(notchWidth: screen.notchSize.width) + 80, 480)
        let rows = min(job.changes.count, 9)
        let height = CGFloat(58 + 46) + CGFloat(rows) * 22 + (job.changes.count > rows ? 8 : 0)
        // Under the notch, and under Guide's strip (it's showing while Guide talks).
        let top = screen.frame.maxY - screen.notchSize.height - GuideStrip.height - 8
        let frame = NSRect(x: screen.notchCenterX - width / 2, y: top - height, width: width, height: height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.appearance = NSAppearance(named: .darkAqua) // white on black, whatever the Mac is: its scroll bar too
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.becomesKeyOnlyIfNeeded = true
        let host = NSHostingView(rootView: GuideFileList(job: job))
        host.frame = NSRect(origin: .zero, size: frame.size)
        panel.contentView = host
        self.panel = panel
        panel.orderFrontRegardless()
    }

    /// Done (or undone): it stays up a while for Undo, then goes.
    func finished(after seconds: TimeInterval) {
        closeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.close() }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func close() {
        closeWork?.cancel()
        closeWork = nil
        guard let panel else { return }
        self.panel = nil
        panel.orderOut(nil)
    }
}

struct GuideFileList: View {
    @ObservedObject var job: GuideFileJob

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: headerIcon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(headerColor)
                Text(header)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if job.state == .proposed, let folder { // once done, the header names it
                    Text(folder)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1).truncationMode(.head)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(job.changes) { change in row(change) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
            HStack(spacing: 8) {
                Spacer()
                switch job.state {
                case .proposed:
                    Button("Cancel") { GuideStore.shared.cancelFiles() }
                        .buttonStyle(PanelButton(primary: false))
                    if !job.doable.isEmpty {
                        Button(job.actionTitle) { GuideStore.shared.confirmFiles() }
                            .buttonStyle(PanelButton(primary: true))
                    }
                case .done:
                    Button("Show in Finder") { reveal() }
                        .buttonStyle(PanelButton(primary: false))
                    Button("Undo") { GuideStore.shared.undoFiles() }
                        .buttonStyle(PanelButton(primary: false))
                    Button("Close") { GuideFilePanel.shared.close() }
                        .buttonStyle(PanelButton(primary: true))
                case .undone, .cancelled:
                    Button("Close") { GuideFilePanel.shared.close() }
                        .buttonStyle(PanelButton(primary: true))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.black))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
        .padding(2)
    }

    private var header: String {
        switch job.state {
        case .proposed: job.doable.isEmpty ? "Guide can't make these changes" : "\(job.actionTitle)?"
        case .done(let s), .undone(let s): s
        case .cancelled: "Cancelled. Nothing was changed."
        }
    }

    private var headerIcon: String {
        switch job.state {
        case .proposed: job.doable.isEmpty ? "exclamationmark.triangle.fill" : "folder"
        case .done: "checkmark.circle.fill"
        case .undone: "arrow.uturn.backward.circle.fill"
        case .cancelled: "xmark.circle"
        }
    }

    private var headerColor: Color {
        if case .proposed = job.state, job.doable.isEmpty { return .orange }
        return .accentColor
    }

    /// The folder the files are in, when they're all in one.
    private var folder: String? {
        let folders = Set(job.changes.compactMap { $0.source?.deletingLastPathComponent().path })
        guard folders.count == 1, let source = job.changes.first(where: { $0.source != nil })?.source else { return nil }
        return GuideFiles.short(source.deletingLastPathComponent())
    }

    @ViewBuilder private func row(_ change: GuideFileJob.Change) -> some View {
        HStack(spacing: 6) {
            Image(systemName: change.done ? "checkmark" : change.problem != nil ? "exclamationmark.triangle" : icon(change.kind))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(change.problem != nil ? .orange : change.done ? Color.accentColor : .white.opacity(0.5))
                .frame(width: 14)
            switch change.kind {
            case .makeFolder:
                Text("New folder").foregroundStyle(.white.opacity(0.5))
                Text(GuideFiles.short(change.target)).foregroundStyle(.white)
            case .rename, .move:
                Text(change.source?.lastPathComponent ?? "")
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1).truncationMode(.middle)
                Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.4))
                Text(change.kind == .rename ? change.target.lastPathComponent : GuideFiles.short(change.target.deletingLastPathComponent()) + "/")
                    .foregroundStyle(.white)
                    .lineLimit(1).truncationMode(.middle)
                    .layoutPriority(1)
            }
            if let problem = change.problem {
                Text(problem).foregroundStyle(.orange.opacity(0.9)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, weight: .medium))
        .frame(height: 18)
        .help(change.source.map { GuideFiles.short($0) + " → " + GuideFiles.short(change.target) } ?? GuideFiles.short(change.target))
    }

    private func icon(_ kind: GuideFileJob.Change.Kind) -> String {
        switch kind {
        case .rename: "pencil"
        case .move: "arrow.right.doc.on.clipboard"
        case .makeFolder: "folder.badge.plus"
        }
    }

    private func reveal() {
        let urls = job.changes.filter(\.done).map(\.target)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}

private struct PanelButton: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(primary ? .black : .white.opacity(0.85))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(primary ? Color.white : Color.white.opacity(0.12)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}
