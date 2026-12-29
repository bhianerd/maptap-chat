import Messages
import SwiftUI
import WebKit

struct RootView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.night, Theme.deep], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            Graticule(color: .white.opacity(0.04)).ignoresSafeArea()
            switch model.screen {
            case .playing where model.presentationStyle == .expanded:
                PlayView(model: model)
            case .playing:
                CompactPlayingView(model: model)
            case .scores:
                ScoresView(model: model)
            case .home:
                HomeView(model: model)
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct Wordmark: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "mappin.and.ellipse").foregroundStyle(Theme.pin)
            Text("MapTap").foregroundStyle(Theme.chart)
            Text("Chat").foregroundStyle(Theme.sea)
        }
        .font(.system(size: 24, weight: .heavy, design: .rounded))
    }
}

// MARK: - Home (compact drawer)

private struct HomeView: View {
    @ObservedObject var model: AppModel
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            Wordmark()

            if let game = model.game, !game.players.isEmpty {
                Text("\(names(game)) played \(game.title). Scores stay hidden until you play. Your turn!")
                    .font(.system(.footnote, design: .rounded))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.85))
            } else {
                Text("Play today's map, then send your score. Friends take their turn and the scores show once everyone's played.")
                    .font(.system(.footnote, design: .rounded))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.7))
            }

            TextField("Your name", text: $model.name)
                .focused($nameFocused)
                .autocorrectionDisabled()
                .font(.system(.body, design: .rounded))
                .foregroundStyle(.white)
                .padding(10)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

            Button { model.play() } label: {
                Label("Play today's map", systemImage: "globe.americas.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(PinButtonStyle(fill: Theme.pin))

            #if DEBUG
            DebugBar(model: model)
            #endif
        }
        .padding(16)
        .frame(maxWidth: 460)
        // Typing in the compact drawer is cramped; expand when the name field is tapped.
        .onChange(of: nameFocused) { _, focused in
            if focused { model.requestStyle(.expanded) }
        }
    }

    private func names(_ game: GameState) -> String {
        let all = game.players.map(\.name)
        return all.count <= 2 ? all.joined(separator: " and ") : "\(all[0]) and \(all.count - 1) others"
    }
}

#if DEBUG
/// Debug builds only: lets one simulator play both sides of a chat.
private struct DebugBar: View {
    @ObservedObject var model: AppModel
    var body: some View {
        HStack(spacing: 8) {
            Toggle(isOn: $model.debugFriend) { Text("Play as Sam").font(.caption2.monospaced()) }
                .toggleStyle(.button)
                .tint(Theme.sea)
            Button("Fake share") { model.debugFakeShare() }
                .font(.caption2.monospaced())
                .buttonStyle(.bordered)
        }
        .accessibilityIdentifier("debug-bar")
    }
}
#endif

// MARK: - Playing

private struct PlayView: View {
    @ObservedObject var model: AppModel
    @State private var askingForScore = false
    @State private var typedScore = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { model.close() } label: { Image(systemName: "xmark").font(.headline) }
                    .foregroundStyle(.white.opacity(0.8))
                    .accessibilityLabel("Close MapTap")
                if model.isLoading { ProgressView().tint(Theme.sea) }
                Spacer()
                if let result = model.captured {
                    Button { model.send(result) } label: {
                        Label("Send \(result.score) to chat", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(PinButtonStyle(fill: Theme.pin))
                } else {
                    Button("Done? Send score") { askingForScore = true }
                        .buttonStyle(PinButtonStyle(fill: Theme.sea.opacity(0.3)))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Theme.night)

            WebViewContainer(webView: model.webView)
                .ignoresSafeArea(edges: .bottom)
        }
        .alert("Send your score", isPresented: $askingForScore) {
            TextField("Final score (e.g. 812)", text: $typedScore).keyboardType(.numberPad)
            Button("Send") {
                if let points = Int(typedScore.filter(\.isNumber)), (0...1000).contains(points) {
                    model.send(.init(day: nil, score: points))
                }
                typedScore = ""
            }
            Button("Cancel", role: .cancel) { typedScore = "" }
        } message: {
            Text("Tip: tap MapTap's Share button on your results and the score is picked up for you.")
        }
    }
}

private struct CompactPlayingView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 12) {
            if let result = model.captured {
                Text("\(result.score)")
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.gold)
                Button { model.send(result) } label: { Label("Send to chat", systemImage: "paperplane.fill") }
                    .buttonStyle(PinButtonStyle(fill: Theme.pin))
            } else {
                Text("Mid-game")
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(Theme.sea)
            }
            HStack {
                Button("Back to the map") { model.requestStyle(.expanded) }
                    .buttonStyle(PinButtonStyle(fill: Theme.sea.opacity(0.3)))
                Button("Close") { model.close() }
                    .buttonStyle(PinButtonStyle(fill: Color.white.opacity(0.08)))
            }
        }
        .padding(16)
    }
}

// MARK: - Scoreboard (after you've played)

private struct ScoresView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let game = model.game {
            let expected = max(model.chatSize, game.players.count)
            let waiting = game.waitingCount(expected: expected)
            let winners = Set(waiting == 0 ? game.winners.map(\.id) : [])
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Wordmark()
                    Text(game.title)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.chart)
                    if waiting == 0 {
                        Text("🏆 \(game.winnerLine)")
                            .font(.system(.headline, design: .rounded))
                            .foregroundStyle(Theme.gold)
                    }
                    ForEach(Array(game.ranked.enumerated()), id: \.element.id) { index, player in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(winners.contains(player.id) ? "🏆" : "\(index + 1).").frame(width: 32, alignment: .leading)
                                Text(player.id == model.localID ? "\(player.name) (you)" : player.name)
                                if player.antipode == true { Text("antipode").font(.caption2).foregroundStyle(Theme.sea) }
                                Spacer()
                                Text("\(player.score)")
                                    .foregroundStyle(winners.contains(player.id) ? Theme.gold : .white)
                            }
                            .font(.system(.body, design: .rounded).weight(.semibold))
                            if let rounds = player.rounds {
                                HStack(spacing: 6) {
                                    ForEach(Array(rounds.enumerated()), id: \.offset) { _, r in
                                        Text("\(r)")
                                            .font(.caption.monospacedDigit().weight(.semibold))
                                            .frame(width: 34)
                                            .padding(.vertical, 3)
                                            .background(roundColor(r).opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
                                    }
                                }
                                .padding(.leading, 32)
                            }
                        }
                        .foregroundStyle(.white)
                    }
                    Text(waiting == 0 ? "Everyone has played." : "Waiting for \(waiting) more…")
                        .font(.system(.footnote, design: .rounded))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.top, 4)
                    #if DEBUG
                    DebugBar(model: model)
                    #endif
                }
                .padding(16)
                .frame(maxWidth: 460, alignment: .leading)
            }
        }
    }

    private func roundColor(_ r: Int) -> Color {
        r >= 90 ? Theme.gold : r >= 70 ? Theme.sea : r >= 40 ? Theme.chart : Theme.pin
    }
}

// MARK: - Bits

private struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
