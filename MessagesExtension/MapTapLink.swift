import Foundation

enum MapTapLink {
    static let host = "maptap.gg"
    static let home = URL(string: "https://maptap.gg/")!

    static func isMapTap(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == self.host || host.hasSuffix("." + self.host)
    }

    /// The link carried by a chat bubble. It opens today's map for friends without the app,
    /// and the `mtc` parameter holds the game's scores for those with it.
    static func url(for state: GameState) -> URL {
        var parts = URLComponents(url: home, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "mtc", value: state.encoded())]
        return parts.url!
    }

    static func state(from url: URL) -> GameState? {
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "mtc" })?.value else { return nil }
        return GameState(encoded: value)
    }
}
