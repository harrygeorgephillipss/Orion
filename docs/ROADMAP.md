# EIDOS roadmap

## Phase 2 (0.2.0): the master brief
Five-tab minimal design, Vault repository (files, links, collections, favorites, connections), Projects with ORION, FIREX and Auralis, habits, calendar, repeating tasks with subtasks and priorities, weekly review, Voice pause/resume and spoken notes, SOUND library views and playlists, the Claude organizer with permission modes and undo, the Intelligence screen, the Identity dossier with per-section switches, and the restricted Wellbeing page. Item by item: [PHASES.md](PHASES.md).

## Phase 1 (0.1.0)
All thirteen modules on Android and iOS from one codebase. Local-first encrypted storage, end-to-end encrypted sync with versioning and conflict copies, version history and trash, biometric app lock and Vault, local reminders, background sync, Claude by cloud function or direct key. CI builds both platforms and tests them on an emulator and a simulator.

## Next: needs accounts or hardware
* **Remote push notifications.** Firebase Cloud Messaging on Android and APNs on iOS. Needs a Firebase project (`google-services.json`, `GoogleService-Info.plist`) and, for iOS, the Apple Developer Program.
* **Signed iOS builds and TestFlight.** Needs the Apple Developer Program; see BUILD_IOS.md, route B1.
* **Real-device test pass** on an Android phone and an iPhone, against the manual checklist in TESTING.md.
* **SOUND streaming.** Spotify and Apple Music browsing and playback control. Needs developer credentials from each service, and follows their terms. No downloading of streamed audio.
* **iOS BGProcessing task** for longer background syncs (Info.plist `BGTaskSchedulerPermittedIdentifiers` and `WorkmanagerPlugin.registerBGProcessingTask`).

## Later: ideas
* Keep the screen awake during the teleprompter (wakelock).
* Transcribe existing recordings, with speaker labels.
* PDF preview and Markdown rendering in the app.
* Home-screen widgets: today's prompt, next task.
* Export everything as a dated archive (Markdown and media).
* Sharing a single piece by link.
