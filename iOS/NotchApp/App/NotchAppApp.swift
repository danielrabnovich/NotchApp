import BackgroundTasks
import SwiftUI
import UIKit

@main
struct NotchAppApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var sync = SyncCenter.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootTabs()
                .environment(sync)
                .environment(sync.tasks)
                .environment(sync.note)
                .environment(sync.macs)
                .environment(sync.asks)
                .environment(sync.library)
                .environment(sync.drops)
                .environment(sync.calendar)
                .environment(sync.weather)
        }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active:
                sync.reconcile()
                sync.resumeIfStopped()
                Task { await sync.drops.sendShared(to: sync.macs.mac?.id) } // From the share sheet.
                sync.tasks.pruneOldCompleted()
                sync.calendar.reload()
                sync.weather.refreshIfStale()
                Task {
                    await sync.syncNow()
                    await sync.macs.updateActivity() // Agents that started while the app was closed.
                    await sync.macs.updateTimerActivity()
                }
                if sync.asks.isWaiting { sync.watchForAnswers() }
            case .background:
                sync.note.saveNow()
                Task { await sync.flush() }
                AppDelegate.scheduleRefresh()
            default:
                break
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // CloudKit's silent pushes, so changes made on the Mac arrive without opening the app.
        application.registerForRemoteNotifications()
        // On the main queue: this delegate is main-actor code, and Swift 6 stops the app when a
        // handler it made runs anywhere else (with `using: nil`, iOS calls it on a background queue).
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshID, using: .main) { task in
            MainActor.assumeIsolated { Self.refresh(task) }
        }
        MainActor.assumeIsolated {
            SyncCenter.shared.start()
            GuideAlerts.register()
            #if DEBUG
            Demo.load(into: SyncCenter.shared)
            #endif
        }
        return true
    }

    // MARK: Background refresh

    /// Now and then while the app is closed: sends what a widget or the share sheet changed (and
    /// fetches), so a task ticked off on the Home Screen reaches the Mac without opening the app.
    static let refreshID = "com.notchapp.NotchApp.iOS.refresh"

    static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func refresh(_ task: BGTask) {
        scheduleRefresh()
        nonisolated(unsafe) let task = task
        let work = Task { @MainActor in
            SyncCenter.shared.reconcile()
            await SyncCenter.shared.drops.sendShared(to: SyncCenter.shared.macs.mac?.id)
            await SyncCenter.shared.syncNow()
            await SyncCenter.shared.flush()
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        // iOS calls this from any queue: @Sendable keeps it off the main actor.
        task.expirationHandler = { @Sendable in work.cancel() }
    }
}
