import SwiftUI
import UIKit

/// The picture inside the chat bubble. Scores stay hidden until everyone has played,
/// so nobody knows the number to beat.
enum ScoreCard {
    @MainActor
    static func image(state: GameState, expected: Int) -> UIImage? {
        let renderer = ImageRenderer(content: CardView(state: state, expected: expected))
        renderer.scale = 2
        return renderer.uiImage
    }

    private struct CardView: View {
        let state: GameState
        let expected: Int

        private var waiting: Int { state.waitingCount(expected: expected) }
        private var done: Bool { waiting == 0 }
        private var rows: [GameState.Player] { done ? state.ranked : state.players }
        private var winnerIDs: Set<String> { done ? Set(state.winners.map(\.id)) : [] }
        /// Grow with the number of players so a one- or two-player card isn't mostly blank.
        private var height: CGFloat { 190 + CGFloat(min(rows.count, 5)) * 46 }

        var body: some View {
            ZStack {
                Theme.chart
                Graticule(color: Theme.ink.opacity(0.07))
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.and.ellipse").foregroundStyle(Theme.pin)
                        Text(state.title.uppercased()).foregroundStyle(Theme.ink)
                        Spacer()
                        Text(done ? "FINAL" : "\(state.players.count)/\(expected)")
                            .font(.system(size: 20, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 4)
                            .background(done ? Theme.pin : Theme.sea, in: Capsule())
                    }
                    .font(.system(size: 30, weight: .heavy, design: .rounded))

                    ForEach(Array(rows.prefix(5).enumerated()), id: \.element.id) { index, player in
                        HStack {
                            Text(done ? (winnerIDs.contains(player.id) ? "🏆" : "\(index + 1).") : "📍")
                                .frame(width: 44, alignment: .leading)
                            Text(player.name).lineLimit(1)
                            Spacer()
                            Text(done ? "\(player.score)" : "• • •")
                                .foregroundStyle(done && winnerIDs.contains(player.id) ? Theme.pin : Theme.ink.opacity(0.55))
                        }
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                    }
                    Spacer(minLength: 0)
                    Text(done ? state.winnerLine : "scores hidden · waiting for \(waiting) more")
                        .font(.system(size: 22, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.ink.opacity(0.6))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .padding(28)
            }
            .frame(width: 600, height: height)
        }
    }
}
