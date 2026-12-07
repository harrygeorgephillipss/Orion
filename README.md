# EIDOS

*Eidos (Greek): form, essence, the shape of a thing.*

EIDOS is one personal ecosystem for Harry's writing, sound, plans and memory. It is built for **Android and iOS from one Flutter codebase**, with the same features, data, security and look on both.

## What's inside

Five tabs, the same on Android and iPhone: **Home · Vault · Create · Plan · SOUND**, under one header with Search, Intelligence and You. Swipe sideways to move between tabs. EIDOS opens with its intro, drawn live (not a video), after which the mark and the name glide into the header.

| Area | What it does |
|---|---|
| **Home** | Greeting, date and time, today's priorities, upcoming tasks, journal, active projects, recent notes and recordings, music, Claude status, quick capture. Widgets can be hidden and reordered. |
| **Vault** | Notes with pictures (choose one or take one), files (originals kept), links, collections, tags, favorites, pins, recently opened, connections between items. **Private** notes and **Wellbeing** sit behind Face ID / fingerprint and are never searched, organized or sent to Claude. |
| **Create** | Journal (optional mood, milestones, Claude replies kept beside your words), Voice Studio (record with pause, or speak a note that is transcribed), Visual Diary, Creative Studio (poems, stories, scripts, open mic and recitation notes, reel beats, teleprompter). |
| **Plan** | Today, reminders (ring when EIDOS is closed), tasks (priorities, subtasks, repeats), habits, projects, calendar, weekly review. |
| **SOUND** | Your own music files only: tracks, artists, albums, playlists (including ones Claude builds from your library), favorites, recent plays, shuffle and repeat. No streaming services. |
| **Intelligence** | Write to Claude. No preset prompts: you write what you want, plus optional standing instructions that start empty. Claude also organizes new items in the background (Read, Suggest, Automatic or Execute), with every change logged and undoable. |
| **You** | Identity with a Claude switch per section, cloud sync, security, Claude access, recovery, import from the web edition, appearance. |

How each brief item stands: [docs/PHASES.md](docs/PHASES.md). Detailed module design: [docs/MODULES.md](docs/MODULES.md).

## Two editions, one identity

* **The app** (this repository): Android and iPhone, offline-first. It has encrypted storage, Face ID and fingerprint unlock, real voice recording, reminders and background sync.
* **The web edition**: [EIDOS on Claude](https://claude.ai/artifact/85uYfcSZZXEnBQwN2vpuwu). It has every area above, saved privately to your Claude account, so it works on any phone or laptop with no install. Claude and dictation are built in. It keeps backups as JSON files, which the app imports through **You › Import from the web edition**.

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
