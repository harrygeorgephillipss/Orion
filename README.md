# EIDOS

*Eidos (Greek): form, essence, the shape of a thing.*

EIDOS is one personal ecosystem for Harry's writing, sound, plans and memory. It is built for **Android and iOS from one Flutter codebase**, with the same features, data, security and look on both.

## What's inside

| Module | What it does |
|---|---|
| **Home** | Greeting, today's journal page, tasks due today, next aspiration step, quick capture and all modules |
| **Notes** | Notes with tags and pins |
| **Vault** | Private notes behind Face ID / Touch ID / fingerprint / passcode; hidden from search |
| **Journal** | One page a day, mood, Hinglish prompts, "Reflect with Claude" |
| **Voice Studio** | Record and play AAC voice notes (plays on iPhone and Android alike) |
| **Visual Diary** | Photos and short videos with a line about the moment |
| **Planner** | Tasks with dates and reminders that fire on every device |
| **Aspirations** | Goals, the reason behind them, milestones, Claude-suggested steps |
| **Creative Studio** | Poems, stories, lyrics, scripts; Claude as honest second reader; reel beats and a teleprompter |
| **SOUND** | Your own music library: import, play, tag by mood; follows you across devices |
| **Claude** | "Ask Claude" chat plus Claude inside Journal, Aspirations and Creative Studio |
| **Identity** | Who you are in your words; shared with Claude only if you allow it |
| **Cloud sync** | End-to-end encrypted sync through your own Supabase project |
| **Search** | One search across everything: words, `#tags`, `in:journal` |

Detailed module design: [docs/MODULES.md](docs/MODULES.md).

## Two editions, one identity

* **The app** (this repository): Android and iPhone, offline-first. It has encrypted storage, Face ID and fingerprint unlock, real voice recording, reminders and background sync.
* **The web edition**: [EIDOS on Claude](https://claude.ai/artifact/85uYfcSZZXEnBQwN2vpuwu). It has all thirteen modules, saved privately to your Claude account, so it works on any phone or laptop with no install. Claude, dictation and read-aloud are built in. It keeps backups as JSON files, which the app imports through **You › Import from the web edition**.

## How it is built

* **Flutter 3.32.8 / Dart 3.8**, one shared codebase (`lib/`). Platform-specific behaviour is limited to navigation conventions, permissions and native settings.
* **Local-first.** Everything is stored on the device in SQLite, encrypted with AES-256-GCM. The key lives in the iOS Keychain or Android Keystore-backed storage.
* **Sync** through your own Supabase project. Records and media are encrypted on the device before upload, so the server holds only ciphertext. Every record has a UUID, UTC timestamps, a version number and a device id. The server accepts only newer versions. Conflicts keep both sides, and every change goes to version history.
* **Claude** is reached through a Supabase Edge Function, which keeps the API key on the server, or directly with your own key held in secure storage.

Details: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Build

* Android: [docs/BUILD_ANDROID.md](docs/BUILD_ANDROID.md)
* iOS: [docs/BUILD_IOS.md](docs/BUILD_IOS.md)
* Cloud (Supabase + Claude): [docs/SETUP_CLOUD.md](docs/SETUP_CLOUD.md)

Every push to `main` runs [`.github/workflows/build.yml`](.github/workflows/build.yml), which has three jobs:

1. Shared Dart analysis and unit tests.
2. An Android release APK, plus integration tests on an Android emulator.
3. An unsigned iOS build, plus integration tests on an iPhone simulator.

The APK and the unsigned IPA are attached to each run as downloads.

## What is verified, and where

Nothing is claimed to work on a platform until it has been tested on that platform. The live matrix is in [docs/TESTING.md](docs/TESTING.md). Hardware features (camera, microphone, biometrics, notifications, background refresh) need a real phone of each kind and are marked as untested until someone checks them.

## Roadmap

[docs/ROADMAP.md](docs/ROADMAP.md) covers the next phases: remote push through FCM and APNs, streaming services in SOUND, signed iOS builds with TestFlight, and iOS background processing.
