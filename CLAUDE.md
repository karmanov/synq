# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Synq is an iOS/iPadOS 27 SwiftUI client for Synology Download Station (Swift 6, Xcode 27.2+, XcodeGen). No third-party dependencies.

## Commands

```bash
# Regenerate Synq.xcodeproj and Info.plist after changing project.yml or adding/removing/renaming app source files
xcodegen generate

# SynqKit unit tests (run on the macOS host, no simulator)
swift test --package-path Packages/SynqKit

# Single test: <SuiteType>/<functionName>, not the @Test display string
swift test --package-path Packages/SynqKit --filter SynologyClientTests/listTasksWithSessionRefresh

# App tests (need a simulator; pick a name from `xcrun simctl list devices available`)
xcodebuild test -project Synq.xcodeproj -scheme Synq -destination 'platform=iOS Simulator,name=<device>' CODE_SIGNING_ALLOWED=NO

# Build the app without signing
xcodebuild -project Synq.xcodeproj -scheme Synq -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The app tests cover `DownloadStore` and `TrackedDownloads` only. There are no UI tests and no linter, so check view changes in the simulator.

For device builds, copy `Config/Local.xcconfig.template` to `Config/Local.xcconfig` (gitignored) and set `DEVELOPMENT_TEAM`. `Config/Shared.xcconfig` includes it optionally.

## Project configuration

- `project.yml` is the source of truth. `Synq.xcodeproj`, `Synq/Resources/Info.plist` and `Synq/Widgets/Info.plist` are XcodeGen output; hand edits to them are lost on the next generate.
- The iOS deployment target is set in three places that must stay in step: `project.yml`, `Config/Shared.xcconfig` and `Packages/SynqKit/Package.swift`.
- SynqKit also declares macOS 15 so its tests run on the host. Keep iOS-only frameworks (UIKit) out of it.

## Architecture

```
SwiftUI views -> DownloadStore (@MainActor @Observable) -> SynologyClient (actor) -> DSM /webapi
   Synq/Sources/Views     Synq/Sources/State                  Packages/SynqKit
```

**SynologyClient** is bound to one `ServerProfile`. The store keeps a single client, for the active profile.
- Login is lazy: every authenticated call goes through `withAuthenticatedSession`, which logs in if there is no `sid`. On a `SynologyError.isSessionExpired` code it logs in again and retries once. New authenticated endpoints should use it too.
- API paths and versions are negotiated through `SYNO.API.Info` (`query.cgi`) before login. `endpoint(for:defaultPath:preferredMaxVersion:)` clamps to what the NAS supports and falls back to the hardcoded path if discovery failed. A new API must also be added to the query list in `fetchAPIInfo`.
- Responses use the `SynologyResponse<T>` envelope. Failures arrive as `success: false` with a numeric code and are thrown as `SynologyError.apiError`. Batch task actions can succeed overall but fail per task, which throws `partialTaskFailure`.
- Every request goes through `execute`, which attaches a `ServerTrustDelegate`. It accepts system-trusted certificates plus the one whose SHA-256 fingerprint the user confirmed (`ServerProfile.trustedCertificateFingerprint`); anything else throws `untrustedCertificate`, and `ServerSetupSheet` asks the user. Each client needs its own `URLSession`, because a reused connection skips the check. iOS still blocks self-signed certificates on full domain names; IP addresses and `.local` names work. Never add a general "ignore certificate errors" option. The `URLProtocol` fakes do no TLS, so check changes here against a real HTTPS server.
- `SynologyError` and its code descriptions live in `Models/ServerProfile.swift`.

**Models** tolerate DSM's inconsistent JSON: byte counts and speeds may be numbers or strings (`decodeLossyInt64IfPresent`), and unrecognized `TaskStatus`/`TaskType` values decode to `.unknown`.

**DownloadStore** is the only app-level state object. `SynqApp` creates it and passes it down through view initializers, not the environment.
- It polls while the scene is active (`scenePhase`), at the profile's interval with a 2-second minimum. In the background it polls only while `DownloadTracker` has background time. Each poll replaces `tasks` wholesale, so views look tasks up by ID instead of holding on to a copy.
- Every server change goes through `replaceClient`, which clears all data loaded from the previous server. Only `init` and `refresh` set `client` directly; `refresh` does so to retry when the Keychain could not be read, and keeps the same `connectionID`. Reset new per-server state there. After awaiting a client call, compare `connectionID` before writing state, so a late response from a replaced server is dropped; views holding per-server `@State` reset it in `.onChange(of: store.connectionID)`.
- `saveProfile` signs in first and writes the Keychain only on success. Each client gets its own in-memory copy of the password (`makeClient`), so a replaced client cannot pick up a newer one.
- Error handling has two styles: sheet-driven operations (`createTask`, `saveProfile`, `updateSpeedLimits`) throw to the caller, while `refresh` and pause/resume/delete set `errorMessage`, which `TaskListView` displays.
- Passwords are persisted only through `CredentialStore` (Keychain), keyed by profile ID. UserDefaults holds only non-secret profile metadata.

**Live Activity**: one card follows the downloads the user added or tracked. `DownloadStore.refresh()` passes every successful poll to `DownloadTracker`, which owns the `Activity` and the `BGContinuedProcessingTask` that keeps Synq running in the background.
- `TrackedDownloads` holds the logic without ActivityKit; put new rules and their tests there. `Synq/Shared` is compiled into both the app and the `SynqWidgets` extension, which draws the card.
- The card outlives the app process: `DownloadTracker.init` picks it up again from `ContentState.trackedIDs`. It turns stale by itself when updates stop.
- Background tasks do not run in the simulator, so check that part on a device. iOS shows its own progress card for the task next to ours.

**Layout**: `RootView` switches on horizontal size class between a three-column `NavigationSplitView` and a `NavigationStack`. Both share `TaskListView`; its `showCompactFilterBar` flag enables the controls that the sidebar otherwise provides.

## Testing

- Tests use Swift Testing (`@Suite`/`@Test`). The "Executed 0 tests" line in the output is the empty XCTest pass; read the later "Test run with N tests" line.
- `Synq/Tests` runs the real `DownloadStore` against `FakeNAS`, a `URLProtocol` that answers for `https://<name>.test`; pass `FakeNAS.sessionConfiguration` to every store a test creates. Its server settings are shared static state, so put new store tests in the existing `.serialized` `DownloadStoreTests` suite. To test late responses, set `heldMethod` and use `waitForHeldRequest()`/`releaseHeldRequests()` instead of sleeping. Use `connect(_:)` to save a server: it waits for the first refresh and stops polling.
- SynqKit network tests stub `URLSession` with `MockURLProtocol`, whose `handler` is a shared static. Put new ones in the existing `.serialized` `SynologyClientTests` suite; a separate suite would run in parallel and overwrite the handler.
- Use `SyncInMemoryCredentialStore` for credentials. `InMemoryCredentialStore.loadPassword` always returns `nil`.
