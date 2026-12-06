# EIDOS roadmap

## Phase 1: this release
All thirteen modules on Android and iOS from one codebase. Local-first encrypted storage, end-to-end encrypted sync with versioning and conflict copies, version history and trash, biometric app lock and Vault, local reminders, background sync, Claude by cloud function or direct key. CI builds both platforms and tests them on an emulator and a simulator.

## Phase 2: needs accounts or hardware
* **Remote push notifications.** Firebase Cloud Messaging on Android and APNs on iOS. Needs a Firebase project (`google-services.json`, `GoogleService-Info.plist`) and, for iOS, the Apple Developer Program.
* **Signed iOS builds and TestFlight.** Needs the Apple Developer Program; see BUILD_IOS.md, route B1.
* **Real-device test pass** on an Android phone and an iPhone, against the manual checklist in TESTING.md.
* **SOUND streaming.** Spotify and Apple Music browsing and playback control. Needs developer credentials from each service, and follows their terms. No downloading of streamed audio.
* **iOS BGProcessing task** for longer background syncs (Info.plist `BGTaskSchedulerPermittedIdentifiers` and `WorkmanagerPlugin.registerBGProcessingTask`).

## Phase 3: ideas
* Keep the screen awake during the teleprompter (wakelock).
* Transcribe voice notes into journal text.
* Home-screen widgets: today's prompt, next task.
* Export everything as a dated archive (Markdown and media).
* Sharing a single piece by link.
