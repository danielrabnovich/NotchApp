import Foundation
import NotchKit

/// Reads what's being typed as a live card (`LiveCard`), with the cities it needs and what the app
/// knows about here.
@MainActor
final class LiveCards {
    static let shared = LiveCards()

    private var places: Places?
    private var loading = false

    /// The cities, read once in the background: ready by the time a question is a few letters long.
    func load(from url: URL? = Bundle.main.url(forResource: "Places", withExtension: "tsv")) {
        guard places == nil, !loading, let url else { return }
        loading = true
        Task.detached(priority: .userInitiated) {
            let places = Places(contentsOf: url)
            await MainActor.run {
                LiveCards.shared.places = places
                LiveCards.shared.loading = false
                SearchSuggestions.shared.refresh()
            }
        }
    }

    /// The same, at once (tests).
    func loadNow(from url: URL) { places = Places(contentsOf: url) }

    func read(_ text: String) -> LiveCard? {
        load()
        return LiveCard.read(text, places: places, here: here) { QuickAnswers.timeZone(for: $0) }
    }

    /// The city set in Settings. The time zone's isn't a stand-in: it can be hundreds of miles off.
    private var here: Place? {
        let home = AppSettings.shared.homeCity.trimmingCharacters(in: .whitespaces)
        guard !home.isEmpty, let places else { return nil }
        return places.named(home) ?? home.split(separator: ",").first.flatMap { places.named(String($0)) }
    }
}

extension QuickAnswers.Answer {
    init(_ card: LiveCard) {
        let icon = switch card {
        case .globe: "globe"
        case .clock: "clock.fill"
        case .bill: "person.2.fill"
        }
        self.init(title: card.title(), subtitle: card.detail(), copyValue: card.title(), icon: icon)
    }
}
