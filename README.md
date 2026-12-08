# MapTap Chat: play MapTap with friends in iMessage

An iMessage app (it lives in the app drawer above the keyboard) for taking turns on the
[maptap.gg](https://maptap.gg) daily map with friends and comparing scores in the chat.

## How it plays

Turn-based, nobody has to be online at the same time:

1. In a chat, open the app drawer, pick **MapTap Chat**, enter your name once and tap **Play today's map**.
2. Today's MapTap opens inside Messages. When you finish, tap MapTap's own **Share your score** button;
   the app picks up the score and shows **Send 760 to chat**. (If that doesn't work,
   **Done? Send score** lets you type it.)
3. One bubble goes to the chat: "MapTap · Dec 7 · 1 of 2 played". Scores are hidden (• • •)
   and the card says who it's waiting on.
4. Each friend taps the bubble, plays the same map and sends. The same bubble updates in place.
5. Once everyone in the chat has played, the bubble ranks everyone and names the winner
   ("Abs wins MapTap · Dec 7"). Tap it for the full board, with each player's five round scores.

Friends without the app (or on a Mac) get a link that opens maptap.gg in their browser.

## How it works

- No private API calls: maptap.gg runs in a `WKWebView`, so the site makes its own requests
  exactly like in Safari, and your MapTap progress and streak stay in its normal storage.
- The score is read from the text MapTap shares: a small script listens to `navigator.share`,
  `navigator.clipboard.writeText` and copy events. It reads the date line ("December 7"),
  the five round scores and "Final score: 760". Shares without a date (player-made maps,
  Best Of) are ignored.
- The game (day, names, scores, rounds) is stored in the bubble's link, so there is no server.
- Debug builds only have two extra buttons, **Play as Sam** and **Fake share**, so one simulator
  can play both sides of a chat. They aren't in release builds.

See [docs/DECISIONS.md](docs/DECISIONS.md) for why it's built this way.

## Build it

```sh
open MapTapChat.xcodeproj
```

Run the **MapTapChat** scheme on an iPhone simulator or your phone; Xcode opens Messages and
the app shows up in the drawer. Signing is set to team `KDH8H294B2` with bundle IDs
`com.bhianerd.maptapchat` and `com.bhianerd.maptapchat.messages`. `project.yml` is an
[XcodeGen](https://github.com/yonaskolb/XcodeGen) spec that matches the checked-in project.

From the command line:

```sh
xcodebuild -project MapTapChat.xcodeproj -scheme MapTapChat -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/dd build
```

## Files

| File | What it does |
| --- | --- |
| `MessagesExtension/MessagesViewController.swift` | Messages lifecycle, reading tapped bubbles, sending scores |
| `MessagesExtension/AppModel.swift` | The shared web view, the share hook, screens, debug second player |
| `MessagesExtension/GameState.swift` | The game stored in the bubble, and the share-text parser |
| `MessagesExtension/RootView.swift` | Drawer home, the map, the scoreboard |
| `MessagesExtension/ScoreCard.swift` | Draws the bubble picture (hidden scores until everyone's done) |
| `MessagesExtension/Theme.swift` | MapTap Chat's own colours and chart-grid look |
| `MessagesExtension/MapTapLink.swift` | Builds and reads the bubble's maptap.gg link |
| `App/Assets.xcassets`, `MessagesExtension/Assets.xcassets` | The app and drawer icons |

## Before sharing it beyond friends

This is fine for personal use on your own devices. MapTap is someone else's game, so putting
this on the App Store would need their permission. The app uses its own name and look, not
MapTap's logo or artwork.
