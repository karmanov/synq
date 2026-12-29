# Synq

An open-source **iOS and iPadOS** client for **Synology Download Station**, built with Swift 6 and SwiftUI.

## Features

- **Adaptive iPhone & iPad UI**: `NavigationSplitView` sidebar + detail inspector on iPadOS, `NavigationStack` on iPhone.
- **Download Management**:
  - Create downloads from URLs / magnet links (with clipboard paste) or `.torrent` / `.nzb` files.
  - Pause, resume, and delete single or multiple tasks (swipe actions, context menus, and batch selection).
  - Filter by status (All, Active, Downloading, Seeding, Paused, Completed, Error), search, and sort.
- **Live Activity**: follow downloads on the iPhone and iPad Lock Screen. iOS decides how long Synq may keep updating it in the background.
- **Detailed Inspection & Stats**:
  - Live global download/upload speeds and configurable polling interval.
  - Per-task progress, speeds, ETA, share ratio, destination, files, trackers, and connected peers.
  - Configure Download Station global max download/upload speed limits.
- **Security & Privacy**:
  - Passwords are stored exclusively in the **iOS Keychain** (`Security` framework), never in `UserDefaults` or source control.
  - Works with the NAS's built-in self-signed certificate: you confirm its fingerprint once, and Synq then accepts that certificate for that server, besides those iOS already trusts.
  - Signing credentials (`DEVELOPMENT_TEAM`) are kept in a gitignored `Config/Local.xcconfig`.

## Requirements

- Xcode 27.2+ (iOS / iPadOS 27.0 SDK)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- A Synology NAS running DSM with **Download Station** installed

## Getting Started

1. **Configure local signing (never committed to Git):**

   ```bash
   cp Config/Local.xcconfig.template Config/Local.xcconfig
   ```

   Edit `Config/Local.xcconfig` and set your Apple Developer `DEVELOPMENT_TEAM` (and optionally `PRODUCT_BUNDLE_IDENTIFIER`).

2. **Generate the Xcode project:**

   ```bash
   xcodegen generate
   open Synq.xcodeproj
   ```

3. **Run unit tests:**

   ```bash
   swift test --package-path Packages/SynqKit
   xcodebuild test -project Synq.xcodeproj -scheme Synq -destination 'platform=iOS Simulator,name=<device>' CODE_SIGNING_ALLOWED=NO
   ```

## License

MIT License — see [LICENSE](LICENSE).
