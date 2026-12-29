import Foundation

/// One chat's game for one daily MapTap map: who has played and what they scored.
struct GameState: Codable, Equatable {
    struct Player: Codable, Equatable, Identifiable {
        var id: String      // the Messages participant id of this device in this chat
        var name: String
        var score: Int      // MapTap final score (0–1000)
        var rounds: [Int]?  // the five round scores, when the share text had them
        var antipode: Bool?
    }

    var v = 1
    /// MapTap has no game number, so the day is keyed by its share date, e.g. "December 7".
    var day: String
    var players: [Player] = []

    var title: String { "MapTap · \(GameState.shortDay(day))" }

    /// Highest score first; ties keep the order people played in.
    var ranked: [Player] {
        players.enumerated()
            .sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }
            .map(\.element)
    }

    /// Everyone sharing the top score (more than one on a tie).
    var winners: [Player] {
        guard let top = ranked.first?.score else { return [] }
        return ranked.filter { $0.score == top }
    }

    var winnerLine: String {
        let names = winners.map(\.name)
        switch names.count {
        case 0: return ""
        case 1: return "\(names[0]) wins \(title)"
        default: return "\(names.dropLast().joined(separator: ", ")) and \(names.last!) tie \(title)"
        }
    }

    func hasPlayed(_ id: String) -> Bool { players.contains { $0.id == id } }

    func waitingCount(expected: Int) -> Int { max(0, expected - players.count) }

    mutating func record(_ player: Player) {
        if let i = players.firstIndex(where: { $0.id == player.id }) {
            players[i] = player
        } else {
            players.append(player)
        }
    }

    /// "December 7" for today's local date (used when a score is typed in by hand).
    static func todayKey(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "MMMM d"
        return f.string(from: date)
    }

    /// "December 7" -> "Dec 7"
    static func shortDay(_ day: String) -> String {
        let parts = day.split(separator: " ")
        guard parts.count == 2 else { return day }
        return "\(parts[0].prefix(3)) \(parts[1])"
    }

    // MARK: URL-safe encoding

    func encoded() -> String {
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init(day: String, players: [Player] = []) {
        self.day = day
        self.players = players
    }

    init?(encoded: String) {
        var b64 = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let state = try? JSONDecoder().decode(GameState.self, from: data) else { return nil }
        self = state
    }
}

/// Reads a score out of the text MapTap shares or copies at the end of the daily game:
///
///     www.maptap.gg December 7
///     93🎉 81👍 64😐 99🔥 40😬
///     Final score: 812
///
/// The first line can also be "MapTap December 7" (hide-link setting) or "<https://maptap.gg> December 7"
/// (Discord share); " Antipode!" and a "🔥 N day streak" line are optional.
enum ShareParser {
    struct Result: Equatable {
        var day: String?    // "December 7"; nil only for a score typed in by hand
        var score: Int
        var rounds: [Int]? = nil
        var antipode = false
    }

    private static let months = "January|February|March|April|May|June|July|August|September|October|November|December"

    static func parse(_ text: String) -> Result? {
        guard let scoreMatch = match(text, #"Final score:\s*(\d+)"#),
              let score = Int(scoreMatch.groups[0]) else { return nil }
        // Daily games only: player maps and Best Of maps share a title instead of a date.
        guard let dateMatch = match(text, "(\(months))\\s+(\\d{1,2})\\b"),
              dateMatch.range.lowerBound < scoreMatch.range.lowerBound,
              let dayNumber = Int(dateMatch.groups[1]), (1...31).contains(dayNumber) else { return nil }

        // Round scores live between the date line and "Final score": "93🎉 81👍 …".
        let between = String(text[dateMatch.range.upperBound..<scoreMatch.range.lowerBound])
        let rounds = allInts(between, #"(\d{1,3})(?=[^\d\s,.])"#)

        return Result(day: "\(dateMatch.groups[0]) \(dayNumber)",
                      score: score,
                      rounds: rounds.count == 5 ? rounds : nil,
                      antipode: text.localizedCaseInsensitiveContains("Antipode!"))
    }

    private static func match(_ text: String, _ pattern: String) -> (range: Range<String.Index>, groups: [String])? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let whole = Range(m.range, in: text) else { return nil }
        let groups = (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
        return (whole, groups.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() })
    }

    private static func allInts(_ text: String, _ pattern: String) -> [Int] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).flatMap { Int(text[$0]) }
        }
    }
}
