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

Filled in from CI run [47790546752](https://github.com/harrygeorgephillipss/Orion/actions/runs/47790546752) (build 17) on commit 599aa90 (7 December 2026), app 0.3.0: 81 shared tests and the analyzer (no issues), and 13 integration tests on the Android emulator, all passed. The same run re-signed the APK with `tool/apk_sign.py`, Google's `apksigner` accepted it, and the emulator installed it, updated it and opened it, taking screenshots through the intro. The iOS job of that run got no macOS runner from GitHub; the iOS column comes from run [47787069149](https://github.com/harrygeorgephillipss/Orion/actions/runs/47787069149) on commit 025b41f, which has the same code except the 4-pixel margins on the intro pictures, where all 13 integration tests passed on the iPhone simulator. Real-device columns stay **Not run** until Harry tries the checklist on his phone.

| Requirement | Shared | Android CI | iOS CI | Android device | iPhone device |
|---|---|---|---|---|---|
| App builds (release) | n/a | Pass | Pass (unsigned) | Not run | Not run |
| Local storage (SQLite, persist and reload) | n/a | Pass | Pass | Not run | Not run |
| Encryption (AES-GCM, key in secure storage) | Pass | Pass | Pass | Not run | Not run |
| Version history, trash, restore | n/a | Pass | Pass | Not run | Not run |
| Conflict resolution and recovery | Pass | Pass | Pass | Not run | Not run |
| Passphrase key wrapping (second device) | Pass | Pass | Pass | Not run | Not run |
| Search | Pass | Pass | Pass | Not run | Not run |
| Every screen opens (navigation) | n/a | Pass | Pass | Not run | Not run |
| Swipe between tabs; the tab bar follows; Back returns to Home | n/a | Pass | Pass | Not run | Not run |
| Tab bar dot follows the page; list edges fade; entrance after the intro | Pass | n/a | n/a | Not run | Not run |
| Intro drawn stroke by stroke by the phone's own renderer (lit pixels at 0 s, 1 s and 2.3 s)§ | Pass | Pass | Pass | Not run | Not run |
| Intro hands over: the mark and name land in the header, the app is usable | Pass | Pass | Pass | Not run | Not run |
| Intro on screen in the release build, black launch screen, no box around pictures | n/a | Pass (screenshots) | Not run | Not run | Not run |
| Biometric app lock and Vault | n/a | Not run | Not run | Not run | Not run |
| Permissions prompts | n/a | Not run | Not run | Not run | Not run |
| Audio recording and playback | n/a | Not run | Not run | Not run | Not run |
| Video recording | n/a | Not run | Not run | Not run | Not run |
| Local reminders (notifications) | n/a | Not run | Not run | Not run | Not run |
| Remote push (FCM / APNs) | n/a | Not built | Not built | Not built | Not built |
| Background sync | n/a | Not run | Not run | Not run | Not run |
| Cloud sync with Supabase | n/a | Not run | Not run | Not run | Not run |
| Cross-platform sync (Android ↔ iOS) | n/a | n/a | n/a | Not run | Not run |
| Music: import and playback (SOUND) | n/a | Not run | Not run | Not run | Not run |
| Music: streaming services | n/a | Not built | Not built | Not built | Not built |
| Claude (cloud function and direct key) | n/a | Not run | Not run | Not run | Not run |
| Earlier example projects removed; identity kept | Pass | Pass | Pass | Not run | Not run |
| Saved items, photos, videos and voice notes survive closing and reopening | n/a | Pass | Pass | Not run | Not run |
| Data key: never replaced while items exist; restored from its copy; recovery screen | Pass | Pass | Pass† | Not run | Not run |
| Background task leaves records alone while the app is open | n/a | Pass | Pass | Not run | Not run |
| Reminders: stored, held by the phone, put back, stopped when done | Pass | Pass | Stored only‡ | Not run | Not run |
| Voice note cut short by closing is kept | n/a | Pass | Pass | Not run | Not run |
| Claude organizer: validate, apply, undo, no duplicate tasks | Pass | Pass | Pass | Not run | Not run |
| Claude organizer with a real Claude response | n/a | Not run | Not run | Not run | Not run |
| Minimal controls (dot tabs, dot choices, round check, no ripples) | Pass | Not run | Not run | Not run | Not run |
| Voice pause/resume and spoken notes | n/a | Not run | Not run | Not run | Not run |
| Files import, preview and save a copy | n/a | Not run | Not run | Not run | Not run |
| Opening links (Vault) | n/a | Not run | Not run | Not run | Not run |
| Release-signed APK: apksigner, install, update, open | n/a | Pass | n/a | Not run | n/a |
| Pictures in notes and profile photo | n/a | Not run | Not run | Not run | Not run |
| Offline use | n/a | Pass* | Pass* | Not run | Not run |

† iOS keeps the key only in the Keychain (no second copy); the test checks that a missing key stops the app instead of replacing it.

§ Lit pixels counted on the intro's own canvas, rendered by the device's graphics engine: Android emulator 0, 404 and 3,890 (320 × 640 screen); iPhone simulator 0, 1,106 and 5,803 (393 × 852). A GPU mask drew correctly on the iPhone but not on the Android emulator, so the strokes are drawn on the CPU instead.

‡ The simulator cannot grant notification permission inside a test, so only storage and scheduling logic ran there; the Android emulator checked that the phone holds each reminder, gets it back after it is dropped, and releases it when done.

\* All data is local-first, so offline use is the default path. The integration tests run with no cloud configured, so every passing test ran offline. Sync after reconnecting is in the device checklist.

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
2. **Security:** You › Security › App lock on. Background the app for over a minute and reopen: it asks for Face ID / Touch ID / fingerprint. Vault › Private and Wellbeing ask too.
3. **Permissions:** Create › Voice asks for the microphone; "Speak a note instead" asks for speech recognition on iPhone. Create › Visual › Photo and Video ask for the camera. From library asks for photos on iOS. The first reminder asks for notifications. Deny each once and confirm the app explains instead of crashing.
4. **Audio:** record 10 seconds with a pause in the middle, play it back, open it, add a transcript, run "Summary and tasks".
5. **Spoken note:** tap "Speak a note instead", say a sentence, stop. The text is saved as a voice note.
6. **Video:** record a 10-second video. It plays in the viewer.
7. **Reminder:** add a task two minutes ahead with "Remind me". The notification arrives (allow a few minutes' delay on Android). Mark a daily repeating task done: tomorrow's copy appears once.
8. **Cloud:** set up sync on both phones with the same email and passphrase. a project appears once on both; edit a milestone on one and it updates on the other without a conflict copy.
9. **Cross-platform data:** a note made on Android appears on the iPhone. A voice note recorded on the iPhone plays on Android. A photo and a file from either appear on the other.
10. **Conflict:** put both phones in airplane mode, edit the same note differently on each, then reconnect and sync both. One version wins and the other is in You › Recovery › Conflict copies. Version history shows both.
11. **Recovery:** delete a note on one phone, sync, and see it in Trash on the other. Restore it, and it returns on both.
12. **Claude organizing:** with Claude configured, write a note that mentions a project and something you need to buy. Within a minute of closing it, Intelligence › Activity shows it organized; Undo puts it back. Switch to Suggest mode and confirm nothing changes until Apply.
13. **Background:** leave the app closed for a few hours, then check "Last sync" in Cloud sync and the Activity log.
14. **Offline:** in airplane mode, create items in every area. Reconnect and they sync and get organized.
15. **SOUND:** import an MP3 or M4A named "Artist - Title", play, seek, shuffle, repeat. Artists and Albums group it. Ask Claude for a playlist: it only uses your tracks.
16. **Claude:** Intelligence › Write to Claude replies and mentions items it used. Journal › Ask Claude can keep a reply beside the entry without changing it. Creative › Ask Claude does what you write. A note can take a picture you choose or take. Wellbeing is only used when switched on in the chat. Try Cloud mode and Direct mode.
17. **Look and motion:** no ripples, grey boxes or underlines on tap anywhere; tabs and segments show a dot; pages fade in smoothly on a mid-range phone.
18. **Layout:** a small phone, a large phone and landscape. On a tablet, the side rail appears.
19. **Closing the app:** write a journal entry, take a photo, record a voice note, then swipe EIDOS away from Recents straight after. Open it again: all three are there, and the last words typed are kept.
20. **Reminders with EIDOS closed:** Plan › Reminders › Remind me, "In 1 hour" or a time two minutes ahead. Allow notifications, Background and Auto-start when asked. Swipe EIDOS away and lock the phone: the reminder rings on time. Restart the phone with a reminder pending: it still rings.
21. **Intro:** open EIDOS from closed. The screen is black, then a point of light draws the crescent and the face, the name rises letter by letter, and the mark and name glide into the header while Home settles in. There is no box or line around the mark. You › Appearance can switch it off; with the app lock on, Face ID or the fingerprint is asked for after it.
22. **Swiping:** swipe left and right anywhere on a tab: the next tab follows your finger and settles; the tab bar's dot slides with it. Back from any tab returns to Home first.

Record each result in the table above with the device model and OS version.
