# EIDOS testing matrix

**Rule:** a feature is not called working on a platform until it has been tested on that platform.

How each column is tested:

| Column | Where | How |
|---|---|---|
| Shared | Linux, Dart VM | `flutter test` (unit and widget tests) |
| Android CI | Android 14 emulator (API 34, x86_64) on GitHub Actions | `flutter test integration_test` |
| iOS CI | iPhone simulator (iOS 18, Xcode 16.4) on GitHub Actions | `flutter test integration_test` |
| Android device | a real Android phone | the manual checklist below |
| iPhone device | a real iPhone | the manual checklist below |

Status words: **Pass** (tested and passing), **Fail**, **Not run** (not tested yet), **Builds only** (compiles for the platform, behaviour untested), **Not built** (not implemented in this release).

## Status

The status for this commit is filled in from the CI run that tested it (see the latest run in GitHub Actions).

| Requirement | Shared | Android CI | iOS CI | Android device | iPhone device |
|---|---|---|---|---|---|
| App builds (release) | n/a | Not run | Not run | Not run | Not run |
| Local storage (SQLite, persist and reload) | n/a | Not run | Not run | Not run | Not run |
| Encryption (AES-GCM, key in secure storage) | Not run | Not run | Not run | Not run | Not run |
| Version history, trash, restore | n/a | Not run | Not run | Not run | Not run |
| Conflict resolution and recovery | Not run | Not run | Not run | Not run | Not run |
| Passphrase key wrapping (second device) | Not run | Not run | Not run | Not run | Not run |
| Search | Not run | Not run | Not run | Not run | Not run |
| Every screen opens (navigation) | n/a | Not run | Not run | Not run | Not run |
| Biometric app lock and Vault | n/a | Builds only | Builds only | Not run | Not run |
| Permissions prompts | n/a | Builds only | Builds only | Not run | Not run |
| Audio recording and playback | n/a | Builds only | Builds only | Not run | Not run |
| Video recording | n/a | Builds only | Builds only | Not run | Not run |
| Local reminders (notifications) | n/a | Builds only | Builds only | Not run | Not run |
| Remote push (FCM / APNs) | n/a | Not built | Not built | Not built | Not built |
| Background sync | n/a | Builds only | Builds only | Not run | Not run |
| Cloud sync with Supabase | n/a | Builds only | Builds only | Not run | Not run |
| Cross-platform sync (Android ↔ iOS) | n/a | n/a | n/a | Not run | Not run |
| Music: import and playback (SOUND) | n/a | Builds only | Builds only | Not run | Not run |
| Music: streaming services | n/a | Not built | Not built | Not built | Not built |
| Claude (cloud function and direct key) | n/a | Builds only | Builds only | Not run | Not run |
| Offline use | n/a | Pass by design* | Pass by design* | Not run | Not run |

\* All data is local-first. The integration tests run with no cloud configured, which is the offline path. Sync after reconnecting is in the device checklist.

## Web edition (EIDOS on Claude)

The web edition runs inside a Claude artifact and is tested separately. Headless Chromium drove every module twice: once with no Claude runtime (browser-only storage), and once with a simulated runtime (account storage, Claude, uploads, dictation, downloads). Both passed with no console errors. Covered:

* notes, journal and mood, tasks, aspirations and milestones, creative pieces;
* reel beats and the teleprompter;
* version-history restore, trash and restore;
* the encrypted Vault (create, unlock, save);
* search, identity, backup download, chat, and dictation into a voice note.

Still to check by hand on a phone: real uploads of photos, videos and music; dictation in the Claude app; read-aloud.

## Manual device checklist (run on one Android phone and one iPhone)

1. Install EIDOS (Android: the APK from Actions. iPhone: a signed build, see BUILD_IOS.md).
2. **Security:** You › Security › App lock on. Background the app for over a minute and reopen: it asks for Face ID / Touch ID / fingerprint. Library › Vault asks too.
3. **Permissions:** Voice Studio asks for the microphone. Visual Diary › Photo and Video ask for the camera. From library asks for photos on iOS. The first reminder asks for notifications. Deny each once and confirm the app explains instead of crashing.
4. **Audio:** record 10 seconds, play it back, rename it.
5. **Video:** record a 10-second video. It plays in the viewer.
6. **Reminder:** add a task two minutes ahead with "Remind me". The notification arrives (allow a few minutes' delay on Android).
7. **Cloud:** set up sync on both phones with the same email and passphrase.
8. **Cross-platform data:** a note made on Android appears on the iPhone. A voice note recorded on the iPhone plays on Android. A photo from either appears on the other.
9. **Conflict:** put both phones in airplane mode, edit the same note differently on each, then reconnect and sync both. One version wins and the other is in You › Recovery › Conflict copies. Version history shows both.
10. **Recovery:** delete a note on one phone, sync, and see it in Trash on the other. Restore it, and it returns on both.
11. **Background:** leave the app closed for a few hours, then check "Last sync" in Cloud sync.
12. **Offline:** in airplane mode, create items in every module. Reconnect and they sync.
13. **SOUND:** import an MP3 or M4A, play, seek, skip.
14. **Claude:** Ask Claude replies. Journal › Reflect, Aspirations › Ask Claude and Creative › Honest read all work. Try Cloud mode and Direct mode.
15. **Layout:** a small phone, a large phone and landscape. On a tablet, the side rail appears.

Record each result in the table above with the device model and OS version.
