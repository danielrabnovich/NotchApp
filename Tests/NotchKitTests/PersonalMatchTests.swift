import Testing
@testable import NotchKit

@Suite struct PersonalMatchTests {
    let calendar = ["Berlin wall fall", "Dentist", "Lunch with Sam", "Python workshop", "Super Bowl party", "Mom's birthday dinner"]
    let notes = ["Door code is 4471", "Packing list: charger, passport, adapter"]
    let files = ["Resume 2026.pdf", "Acme invoice March.pdf", "Eiffel tower.jpg", "Budget 2026.xlsx"]

    func hits(_ q: String) -> [PersonalMatch.Hit] {
        calendar.map { PersonalMatch.Hit(kind: .calendar, title: $0, fit: PersonalMatch.fit(query: q, title: $0, kind: .calendar)) }
            + notes.map { PersonalMatch.Hit(kind: .notes, title: $0, fit: PersonalMatch.fit(query: q, title: $0, kind: .notes)) }
            + files.map { PersonalMatch.Hit(kind: .files, title: $0, fit: PersonalMatch.fit(query: q, title: $0, kind: .files)) }
    }

    func decide(_ q: String, guessed: String? = "web") -> PersonalMatch.Decision {
        PersonalMatch.decide(query: q, hits: hits(q), guessed: guessed)
    }

    @Test func rewordingsReadAlike() {
        let expected = ["berlin", "wall", "fall"]
        for q in ["when did the berlin wall fall", "What day did the Berlin Wall fall?", "Day of Berlin Wall fall",
                  "what date did the berlin wall fall", "When’s the Berlin wall fall"] {
            #expect(PersonalMatch.words(q) == expected, "\(q)")
        }
    }

    @Test func typoInALongWordStillMatches() {
        #expect(PersonalMatch.fit(query: "when did teh berln wall fall", title: "Berlin wall fall", kind: .calendar).strength == .strong)
    }

    @Test func historyQuestionKeepsTheAnswerAndShowsTheEventBeside() {
        for q in ["when did the berlin wall fall", "What day did the Berlin Wall fall?", "Day of Berlin Wall fall", "when did teh berlin wall fall"] {
            let d = decide(q)
            #expect(d.primary == nil, "\(q)")
            #expect(d.also?.title == "Berlin wall fall", "\(q)")
        }
    }

    @Test func askingAboutTheEventGoesToTheCalendar() {
        for q in ["when is berlin wall fall", "when's the berlin wall fall thing", "is berlin wall fall on my calendar",
                  "what time is my dentist", "when is lunch with sam", "when is the python workshop", "when is the super bowl party"] {
            #expect(decide(q, guessed: nil).primary == .calendar, "\(q)")
        }
    }

    @Test func sharingAWordIsNotEnough() {
        for q in ["berlin wall", "history of berlin", "how tall was the wall", "best time to visit berlin", "fall foliage near me",
                  "how to find a good dentist", "lunch ideas", "python list comprehension", "when was python created",
                  "what to pack for berlin", "resume tips", "how to write an invoice", "how to make a budget in excel",
                  "Wann fiel die Berliner Mauer"] {
            let d = decide(q)
            #expect(d.primary == nil && d.also == nil, "\(q): \(String(describing: d))")
        }
    }

    @Test func dateQuestionAboutAPublicEventShowsTheRelatedEvent() {
        let d = decide("when is the super bowl")
        #expect(d.primary == nil)
        #expect(d.also?.title == "Super Bowl party")
    }

    @Test func notesAndFiles() {
        #expect(decide("what's the door code", guessed: "notes").primary == .notes)
        #expect(decide("my packing list").primary == .notes)
        #expect(decide("my resume").primary == .files)
        #expect(decide("photo of the eiffel tower", guessed: "files").primary == .files)
        #expect(decide("how tall is the eiffel tower").also?.title == "Eiffel tower.jpg")
    }

    @Test func definitionsStayGeneral() {
        let d = decide("what is a door code")
        #expect(d.primary == nil && d.also == nil)
    }

    @Test func aWhenGuessWithNothingBehindItIsDistrusted() {
        #expect(decide("when is thanksgiving", guessed: "calendar").distrustGuess)
        #expect(decide("when did teh berlin wall fall", guessed: "calendar").distrustGuess)
        #expect(!decide("what's my week", guessed: "calendar").distrustGuess)
    }

    // Found by the unseen cases (scripts/routing/edge-holdout.json).

    @Test func helperVerbsAreNotContentWords() {
        #expect(PersonalMatch.words("what time does the super bowl start") == ["super", "bowl", "start"])
        #expect(decide("what time does the super bowl start").also?.title == "Super Bowl party")
    }

    @Test func nearMeIsNotPersonal() {
        #expect(decide("python workshop near me", guessed: "calendar").primary == nil)
        #expect(decide("eiffel tower opening hours").also == nil)
    }

    @Test func typingJustItsNameMeansIt() {
        #expect(decide("berlin wall fall").primary == .calendar)
        #expect(decide("packing list", guessed: "actions").primary == .notes)
        #expect(decide("dentist").primary == .calendar)
    }

    @Test func whatYearIsADateQuestion() {
        #expect(PersonalMatch.asksWhen("what year did the berlin wall come down"))
        #expect(decide("what year did the berlin wall come down").also?.kind == .calendar)
    }

    @Test func commonSynonymsMeetTheirWord() {
        #expect(PersonalMatch.words("when was the berlin wall torn down") == ["berlin", "wall", "fall"])
        #expect(PersonalMatch.words("the berlin wall fell") == ["berlin", "wall", "fall"])
        #expect(decide("when is mom's bday dinner").primary == .calendar)
        #expect(PersonalMatch.words("dentist appt") == ["dentist", "appointment"])
        // "down" alone isn't "fall": a page that's down, a market that's down.
        #expect(PersonalMatch.words("is the berlin wall website down") == ["berlin", "wall", "website", "down"])
    }

    @Test func trailingWhenAsksWhenItIs() {
        #expect(decide("berlin wall fall is when").primary == .calendar)
    }
}
