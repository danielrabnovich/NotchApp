import Foundation
import Testing
@testable import NotchApp

/// Instant answers as you type: the maths has to be right, and ordinary searches must not turn into sums.
@MainActor
struct QuickAnswerTests {
    private func value(_ q: String) -> String? { QuickAnswers.answer(q)?.copyValue }
    private func f(_ v: Double) -> String { QuickAnswers.format(v, grouping: false) }

    @Test func arithmeticFollowsPrecedence() {
        #expect(value("2+3*4") == f(14))
        #expect(value("(2+3)*4") == f(20))
        #expect(value("10/4") == f(2.5))
        #expect(value("2^10") == f(1024))
        #expect(value("2^3^2") == f(512))
        #expect(value("-2^2") == f(-4))
        #expect(value("2^-1") == f(0.5))
        #expect(value("-3+5") == f(2))
        #expect(value("sqrt(16)+1") == f(5))
        #expect(value("1,000 * 3") == f(3000))
    }

    @Test func wordsForOperators() {
        #expect(value("what is 6 times 7") == f(42))
        #expect(value("12 divided by 4") == f(3))
        #expect(value("calc 9 minus 10") == f(-1))
    }

    @Test func impossibleSumsGiveNothing() {
        #expect(QuickAnswers.answer("1/0") == nil)
        #expect(QuickAnswers.answer("sqrt(-4)") == nil)
        #expect(QuickAnswers.answer("2+") == nil)
        #expect(QuickAnswers.answer("(1+2") == nil)
    }

    @Test func ordinarySearchesAreNotSums() {
        #expect(QuickAnswers.answer("pitch deck") == nil)
        #expect(QuickAnswers.answer("2024") == nil)
        #expect(QuickAnswers.answer("-5") == nil)
        #expect(QuickAnswers.answer("iphone 16 pro") == nil)
        #expect(QuickAnswers.answer("") == nil)
    }

    @Test func percentages() {
        #expect(value("15% of 240") == f(36))
        #expect(value("20% off $50") == f(40))
    }

    @Test func unitConversions() throws {
        let km = try #require(QuickAnswers.answer("5 miles to km"))
        #expect(km.title.hasPrefix(QuickAnswers.format(8.05, maxDecimals: 2)))
        let c = try #require(QuickAnswers.answer("72°F to °C"))
        #expect(c.title.contains(QuickAnswers.format(22.22, maxDecimals: 2)))
        // Different kinds of unit don't convert.
        #expect(QuickAnswers.answer("5 kg to km") == nil)
    }
}
