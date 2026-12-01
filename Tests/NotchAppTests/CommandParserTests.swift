import Foundation
import Testing
@testable import NotchApp

/// Plain-language commands typed in Search: each must become exactly the action it says.
@MainActor
struct CommandParserTests {
    private func first(_ q: String) -> Command.Action? { CommandParser.parse(q).first?.action }

    @Test func timers() {
        #expect(first("timer 10m") == .startTimer(minutes: 10))
        #expect(first("timer 1h 30m") == .startTimer(minutes: 90))
        #expect(first("pomodoro") == .startPomodoro)
        #expect(first("stopwatch") == .startStopwatch)
    }

    @Test func taskLists() {
        #expect(first("tasks: milk, eggs; call mom") == .addTasks(["milk", "eggs", "call mom"]))
        #expect(first("task milk, eggs, bread") == .addTasks(["milk", "eggs", "bread"]))
        #expect(first("todo buy stamps") == .addTasks(["buy stamps"]))
        // A prefix with nothing after it is not a task.
        #expect(first("task ") != .addTasks([""]))
    }

    @Test func volumeAndBrightness() {
        #expect(first("volume 40") == .setVolume(0.4))
        #expect(first("brightness 75") == .setBrightness(0.75))
    }

    @Test func windows() {
        #expect(first("left half") == .window(.leftHalf))
        #expect(first("maximize") == .window(.maximize))
    }

    @Test func helpListsCommands() {
        #expect(CommandParser.parse("/").count > 5)
        #expect(CommandParser.parse("").isEmpty)
    }

    @Test func durations() {
        // Just the duration: callers take "timer " and the like off first.
        #expect(CommandParser.minutes(in: "45 minutes") == 45)
        #expect(CommandParser.minutes(in: "2 hours") == 120)
        #expect(CommandParser.minutes(in: "1h30") == 90)
        #expect(CommandParser.minutes(in: "90s") == 2)
        #expect(CommandParser.minutes(in: "for 45 minutes") == nil)
        #expect(CommandParser.minutes(in: "nothing here") == nil)
    }
}
