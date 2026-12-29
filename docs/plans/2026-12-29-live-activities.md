# Live Activities

**Scope:** a Lock Screen card on iPhone and iPad that follows the downloads the user tracks, with nothing to install on the NAS.

## Behaviour

- One card. It shows one download (name, percentage, speeds, time left, background filling with progress) and "+N more" for other tracked downloads still running.
- Starts on **Add** or **Track Progress**. The most recently tracked download is shown first; when it finishes, the card moves to the next one.
- Ends when no tracked download is still running. The final state stays on the Lock Screen until iOS or the user removes it.
- If updates stop, the card says "Open Synq to update".
- Opening Synq updates the card, but only **Add** or **Track Progress** asks iOS for background time again, because Apple allows such tasks only in response to a user action.
- Dynamic Island: icon and percentage; name and details only when expanded. The API requires this content.

## Design

| Piece | Role |
|---|---|
| `Synq/Shared/DownloadActivityAttributes.swift` | Data shared by the app and the widget extension |
| `Synq/Widgets` | Widget extension that draws the card |
| `TrackedDownloads` | Pure logic: which downloads are tracked and what the card says |
| `DownloadTracker` | Owns the Live Activity and the `BGContinuedProcessingTask` that keeps Synq polling in the background |

`DownloadStore.refresh()` feeds every successful poll to the tracker. While the background task runs and foreground polling is stopped, the tracker calls `refresh()` itself. Replacing the server ends tracking.

## Evidence

| Claim | Evidence | Status |
|---|---|---|
| A Live Activity cannot use the network, so the app has to update it | [Displaying live data with Live Activities](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities) | Verified |
| A continued processing task has network access in the background and shows Apple's own progress card | [Performing long-running tasks](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados) | Verified |
| Its handler may be registered after launch, once per identifier | `BGTaskScheduler.h`, iOS 27.3 SDK | Verified |
| Both cards appear side by side on a device | [harmonyvt/cobalt#50](https://github.com/harmonyvt/cobalt/pull/50); the simulator cannot run background tasks | Open: device test |
| How long iOS keeps the task running for slow or stalled downloads | Not documented | Open: device test |

## Steps

1. Add the shared type, widget extension and tracker. Verify: app builds, extension ID starts with the app ID.
2. Unit-test `TrackedDownloads` and the detection of newly added downloads. Verify: app tests pass.
3. Run against a fake NAS on iPhone and iPad simulators. Verify: Lock Screen screenshots.
4. Test on real devices through TestFlight. Verify: the two open rows above.
