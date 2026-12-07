import Foundation
import NotchSync
import Testing
@testable import NotchApp

/// Tasks going to and from the iPhone app. (Pure conversions: TaskStore itself writes the real
/// tasks file, so it isn't driven from tests.)
@Suite struct TaskSyncTests {
    @Test func aTaskSurvivesTheTripToThePhoneAndBack() {
        let item = TaskItem(title: "Send invoice", note: "March", link: URL(string: "message:%3Cabc%3E"), linkKind: .email,
                            createdAt: Date(timeIntervalSince1970: 10), due: Date(timeIntervalSince1970: 20),
                            nudgedAt: Date(timeIntervalSince1970: 15), modified: Date(timeIntervalSince1970: 12))
        let back = TaskItem(item.synced, nudgedAt: item.nudgedAt)
        #expect(back == item)
    }

    @Test func tasksFromBeforeSyncAreDatedByCreation() {
        let item = TaskItem(title: "Old", createdAt: Date(timeIntervalSince1970: 10))
        #expect(item.synced.modified == Date(timeIntervalSince1970: 10))
    }

    @Test func aNudgeIsntAChangeButAnEditIs() {
        var item = TaskItem(title: "Call", createdAt: Date(timeIntervalSince1970: 10))
        let before = item.synced
        item.nudgedAt = Date()
        #expect(item.synced.sameContent(as: before))
        item.title = "Call back"
        #expect(!item.synced.sameContent(as: before))
        var later = before
        later.modified = Date()
        #expect(later.sameContent(as: before))
    }
}
