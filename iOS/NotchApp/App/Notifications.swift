import NotchSync
import SwiftUI
import UIKit
import UserNotifications

/// Where a tapped notification takes you: RootTabs and AskView follow it.
@MainActor @Observable
final class Router {
    static let shared = Router()
    /// A conversation to open in Ask.
    var conversation: UUID?
    /// A risky step OK'd from a notification: GuideRunView asks for Face ID, then sends it.
    var approve: (run: UUID, step: Int)?
}

/// A notification when a Guide step needs you and the app isn't open, and when a run ends. A
/// step's notification carries the picture of the screen and its answers, so most steps can be
/// OK'd from the Lock Screen: Do It, Skip and Stop; a reply to a question; I've Done It for a
/// hand-off. A step that may not be undoable opens the app for Face ID instead.
@MainActor
enum GuideAlerts {
    private static var told: Set<String> = []

    enum Category {
        static let step = "guide.step"
        static let risky = "guide.risky"
        static let ask = "guide.ask"
        static let handoff = "guide.handoff"
    }

    enum Action {
        static let doIt = "guide.do"
        static let review = "guide.review"
        static let skip = "guide.skip"
        static let stop = "guide.stop"
        static let didIt = "guide.didIt"
        static let reply = "guide.reply"
    }

    /// At launch: the answers each kind of step offers, and who handles them.
    static func register() {
        let center = UNUserNotificationCenter.current()
        center.delegate = NotificationHandler.shared
        // Answering needs the phone unlocked: whoever picks it up off the table can't drive the Mac.
        let doIt = UNNotificationAction(identifier: Action.doIt, title: "Do It", options: [.authenticationRequired],
                                        icon: UNNotificationActionIcon(systemImageName: "checkmark"))
        let review = UNNotificationAction(identifier: Action.review, title: "Review and Do It…", options: [.foreground],
                                          icon: UNNotificationActionIcon(systemImageName: "faceid"))
        let skip = UNNotificationAction(identifier: Action.skip, title: "Skip", options: [.authenticationRequired],
                                        icon: UNNotificationActionIcon(systemImageName: "forward"))
        let stop = UNNotificationAction(identifier: Action.stop, title: "Stop", options: [.destructive],
                                        icon: UNNotificationActionIcon(systemImageName: "stop.fill"))
        let didIt = UNNotificationAction(identifier: Action.didIt, title: "I've Done It", options: [.authenticationRequired],
                                         icon: UNNotificationActionIcon(systemImageName: "checkmark"))
        let reply = UNTextInputNotificationAction(identifier: Action.reply, title: "Answer", options: [.authenticationRequired],
                                                  icon: UNNotificationActionIcon(systemImageName: "arrowshape.turn.up.left"),
                                                  textInputButtonTitle: "Send", textInputPlaceholder: "Your answer")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Category.step, actions: [doIt, skip, stop], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.risky, actions: [review, skip, stop], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.ask, actions: [reply, stop], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.handoff, actions: [didIt, stop], intentIdentifiers: []),
        ])
    }

    static func check(_ replies: [SyncReply]) {
        for reply in replies {
            guard let step = reply.guide else { continue }
            let id = identifier(reply.id)
            if !step.awaiting && !step.isFinal {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
                continue
            }
            let key = "\(reply.id)-\(step.number)-\(step.kind.rawValue)"
            guard !told.contains(key) else { continue }
            told.insert(key)
            guard UIApplication.shared.applicationState != .active else { continue }
            if step.awaiting, let answered = SyncCenter.shared.asks.answeredStep(reply.id), answered >= step.number { continue }
            let content = UNMutableNotificationContent()
            switch step.kind {
            case .done: content.title = "Guide is done"
            case .failed, .stopped: content.title = "Guide stopped"
            case .handoff: content.title = "Your turn on your Mac"
            case .ask: content.title = "Guide has a question"
            default: content.title = step.risky ? "Guide needs your OK (check this one)" : "Guide needs your OK"
            }
            content.body = step.say
            if let typing = step.typing, !step.isFinal { content.body += "\nTypes “\(typing)”" }
            if let files = step.files, !files.isEmpty, !step.isFinal {
                content.body += "\n" + files.prefix(3).joined(separator: ", ") + (files.count > 3 ? " and \(files.count - 3) more" : "")
            }
            content.sound = .default
            content.threadIdentifier = "guide"
            content.interruptionLevel = step.isFinal ? .active : .timeSensitive
            content.userInfo = ["run": reply.id.uuidString, "step": step.number, "conversation": reply.conversation.uuidString]
            if step.awaiting {
                content.categoryIdentifier = switch step.kind {
                case .ask: Category.ask
                case .handoff: Category.handoff
                default: step.risky ? Category.risky : Category.step
                }
            }
            if let image = step.image, let attachment = attachment(image, name: "\(reply.id.uuidString)-\(step.number)") {
                content.attachments = [attachment]
            }
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    static func identifier(_ run: UUID) -> String { "guide-\(run.uuidString)" }

    /// The screen's picture, so a long press (or the expanded Lock Screen notification) shows
    /// what Guide is about to press. iOS moves the file into its own store.
    private static func attachment(_ jpeg: Data, name: String) -> UNNotificationAttachment? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("guide-\(name).jpg")
        guard (try? jpeg.write(to: url)) != nil else { return nil }
        return try? UNNotificationAttachment(identifier: name, url: url, options: [UNNotificationAttachmentOptionsTypeHintKey: "public.jpeg"])
    }

    /// Asked when a run starts, so its steps can reach you with the app closed.
    static func ask() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    /// A notification's button (or the notification itself) was tapped.
    static func handle(run: UUID, step: Int, conversation: UUID?, action: String, text: String?) async {
        let asks = SyncCenter.shared.asks
        let decision: GuideAnswer.Decision? = switch action {
        case Action.doIt: .approve
        case Action.skip: .skip
        case Action.stop: .stop
        case Action.didIt: .didIt
        case Action.reply: .reply
        default: nil
        }
        guard let decision else {
            // The notification itself, or Review: open the run.
            Router.shared.conversation = conversation ?? asks.request(run.uuidString)?.conversation
            if action == Action.review { Router.shared.approve = (run, step) }
            return
        }
        guard let request = asks.request(run.uuidString) else { return }
        // Already answered, or the Mac has moved on: the answer would be for a step that's gone.
        if let answered = asks.answeredStep(run), answered >= step { return }
        if let current = asks.replies[run]?.guide, current.number != step || !current.awaiting || current.isFinal, decision != .stop { return }
        if decision == .reply, text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true { return }
        let item = asks.answerGuide(request, step: step, decision, text: text, send: false)
        let background = UIApplication.shared.beginBackgroundTask(withName: "Guide answer")
        await SyncCenter.shared.sendNow(item)
        UIApplication.shared.endBackgroundTask(background)
    }
}

/// The app's notification delegate: Guide's answers, and opening what a notification is about.
final class NotificationHandler: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = NotificationHandler()

    /// With the app open, its own screens show what a notification would.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        let text = (response as? UNTextInputNotificationResponse)?.userText
        guard let run = (info["run"] as? String).flatMap(UUID.init(uuidString:)), let step = info["step"] as? Int else { return }
        let conversation = (info["conversation"] as? String).flatMap(UUID.init(uuidString:))
        await GuideAlerts.handle(run: run, step: step, conversation: conversation, action: action, text: text)
    }
}
