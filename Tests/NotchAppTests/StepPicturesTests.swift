import Foundation
import Testing
@testable import NotchApp

@MainActor @Suite struct StepPicturesTests {
    @Test func onlyTheStepPicturesGo() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["guide-step-1.jpg", "guide-step-12.jpg", "guide-step-x.jpg", "debug.log", "other.jpg"] {
            try Data().write(to: dir.appendingPathComponent(name))
        }
        GuideRemote.clearStepPictures(in: dir)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["debug.log", "guide-step-x.jpg", "other.jpg"])
    }
}
