# EIDOS architecture

```
lib/
  core/            shared logic, identical on Android and iOS
    record.dart      the one record shape every module uses
    crypto.dart      AES-256-GCM, PBKDF2 key wrapping
    keystore.dart    Keychain / Keystore-backed secrets
    db.dart          SQLite: records, revisions, meta
    store.dart       decrypted in-memory store, history, trash, conflict copies
    conflict.dart    deterministic conflict resolution (pure, unit tested)
    sync.dart        Supabase push/pull, encrypted media
    search.dart      the search engine (pure, unit tested)
    claude.dart      Claude via Edge Function or direct key
    lock.dart        app lock and Vault (local_auth)
    notify.dart      local notifications (reminders)
    background.dart  WorkManager / Background App Refresh
  ui/              screens; follow platform conventions, same identity
tool/configure_native.py   every native Android/iOS setting, applied in CI
supabase/                  database schema and the Claude function
```

## One record shape

| Field | Meaning |
|---|---|
| `id` | UUID v4 (Identity uses one fixed id) |
| `type` | note, vault, journal, voice, visual, task, aspiration, creation, track, identity, chat |
| `data` | the module's JSON content; encrypted at rest and in transit |
| `createdAt`, `updatedAt` | milliseconds since epoch, UTC |
| `version` | +1 on every change |
| `deviceId` | the device that made the last change |
| `deleted` | tombstone; restorable from Recovery |
| `media`, `remoteMedia` | local file name / encrypted cloud object path |

Because both platforms use exactly this shape and the same encryption layout, a note written on Android opens on iOS, and a voice recording made on iOS plays on Android. Voice uses AAC in .m4a, which both platforms decode natively.

## Encryption

* **At rest:** each record's `data` is sealed with AES-256-GCM: a random 12-byte nonce, then the ciphertext, then a 16-byte tag. The data key lives in secure storage: the iOS Keychain (`first_unlock_this_device`, so it is not backed up to iCloud) or Android Keystore-backed storage.
* **In transit and on the server:** record payloads and media files are sealed with the same data key *before* upload. The server holds only ciphertext.
* **Multiple devices:** on the first device, the data key is wrapped with a key derived from the sync passphrase (PBKDF2-HMAC-SHA256, 120,000 iterations, random salt) and stored in `keyring`. Other devices unwrap it with the passphrase, then re-encrypt their local data. Nobody can recover a forgotten passphrase.
* **What the server can see:** ids, record types, versions, timestamps, device ids and file sizes.

## Sync protocol

1. **Pull:** fetch rows where `seq > cursor`. `seq` is a server sequence bumped on every write. Each row is decrypted and resolved against the local copy.
2. **Push:** every record with unsynced changes goes through `push_record()`, which writes only if the incoming version is higher than the server's (optimistic concurrency). Media are encrypted and uploaded first.
3. If a push is rejected, the server's row is fetched, resolved locally and pushed once more.
4. Pull again, then record the time.

Sync runs four seconds after any edit, on app start, from "Sync now", and in the background: about hourly on Android through WorkManager, and on iOS whenever Background App Refresh lets it.

## Conflict resolution (`lib/core/conflict.dart`)

| Situation | Result |
|---|---|
| Record new to this device | insert |
| No local changes, remote newer | take remote |
| Local changes, remote is the version we already knew | keep local, push |
| Both changed to identical content | converge |
| Both changed, one deleted it | the edit wins: deleting never loses writing |
| Both changed | later `updatedAt` wins; ties go to the higher device id, so every device agrees; **the loser becomes a conflict copy** |

The losing side is always written to version history as well. Conflict copies appear in You › Recovery, where you can keep them or trash them.

## Recovery

* **Version history:** the last 25 versions of every record, each with time, device and reason (edit, delete, restore, sync, conflict). Any version can be restored.
* **Trash:** deletions are tombstones that sync, so restoring an item restores it everywhere.
* **Conflict copies:** kept as separate records until you decide.
* **Unreadable records** (for example, encrypted with another key) are counted in About instead of crashing the app.

## Where the platforms differ

| Concern | Android | iOS |
|---|---|---|
| Navigation | Material `NavigationBar`; rail ≥ 840 px | `CupertinoTabBar`; rail ≥ 840 px; swipe-back |
| Controls | Material segmented buttons, date and time pickers | Cupertino segmented control, date picker, dialogs |
| Biometrics | `FlutterFragmentActivity`, BiometricPrompt | Face ID / Touch ID, `NSFaceIDUsageDescription` |
| Secure storage | Keystore-backed encrypted storage | Keychain, `first_unlock_this_device` |
| Background | WorkManager periodic job | Background App Refresh (`fetch`) |
| Notifications | channel `eidos_reminders`, POST_NOTIFICATIONS on 13+ | permission asked on first reminder |
| Permissions | manifest permissions, asked at first use | usage descriptions in Info.plist |
| Minimum OS | Android 7.0 (API 24) | iOS 14.0 |

All of these are set in `tool/configure_native.py`. The look, layout, wording, data and features are shared.

## Claude organizer (0.2)

`lib/core/organizer.dart` runs the brief's pipeline on the device:

1. **Capture and save.** Every change a person makes goes to the encrypted local database first.
2. **Queue.** `Store.onUserChange` hands eligible items (notes, files, links, voice, visual, creative; journal only if allowed) to a queue kept in the local database. Edits within 20 seconds coalesce. Items open in an editor wait.
3. **Permission check.** Nothing runs while Claude is paused or not configured. Private, Identity, Wellbeing, activity and settings are never eligible.
4. **Claude.** One request per item, without identity context, asking for a strict JSON answer.
5. **Validation.** `parseSuggestion` keeps only known projects and item ids, normalizes tags, caps counts, and accepts a due date only in `YYYY-MM-DD` form when the item states it.
6. **Update.** Read mode stores a summary only. Suggest mode waits for approval. Automatic adds tags and links, and fills collection and project only when empty. Execute may also re-file. Tasks get deterministic ids, so retries never duplicate them, and they never get a reminder on their own.
7. **Activity log and undo.** Each step is an `activity` record holding the previous values and the created task ids.

Idempotency: each item carries `org.fp`, a fingerprint of its content. Unchanged content is never sent twice. Failures retry with backoff (30 s, 1 min, 2 min, … up to an hour), and after five tries the failure is logged. The background task (WorkManager / Background App Refresh) organizes up to three items per run.

Sync is end-to-end encrypted, so the server cannot organize anything: organizing happens on whichever device has the item, through that device's Claude route.

## Seeds

`lib/core/seeds.dart` creates the non-sensitive identity fields with `Store.seed`: version 1, an old timestamp and nothing to push. Any real edit from another device replaces a seed during sync without making a conflict copy. Earlier versions also started with three example projects; at Harry's request they are no longer created, and copies already on a phone are removed at start (a synced copy leaves a tombstone, hidden from Trash).

### Keeping what is saved

* **The data key is never replaced while items exist.** It lives in secure storage, with a second copy in Android's private `no_backup` folder (left out of cloud backups and device transfers). The database holds a key check sealed with the key. At start (`lib/core/datakey.dart`) a key is used only if it opens the key check, or, for older installs, one of the newest records; a missing copy is repaired from the other. A new key is made only when nothing is saved yet, and only by the app. If saved items exist and no key fits, the app shows a recovery screen and changes nothing.
* **Background tasks are careful.** They never make or repair a key, never change starting data, and leave records alone while the app was in the foreground in the last three minutes (a heartbeat in the database). When they do change records, the app reloads on its return. They never close the database: in the app's process it is the same connection.
* **Editors save when the app is left.** Each open editor registers a save; leaving the app (home, app switcher, screen off) saves them all at once, on top of saving while typing.
* **Captures survive Android closing EIDOS.** If the phone stops EIDOS while the camera is open, the photo or video it returns is saved at the next start (`retrieveLostData`). Voice notes are listed from their first second and are finished and saved when the app is left (Android gives a background app only silence from the microphone), so leaving EIDOS mid-recording keeps a playable note.

### Reminders

Reminders are tasks with `remind` on (Plan › Reminders, or the task sheet). The phone holds them as exact alarms (`USE_EXACT_ALARM` on Android 13+, `SCHEDULE_EXACT_ALARM` on 12); repeating ones are repeated by the system. They are matched to the stored tasks when the app starts or returns, after sync, and in the background task, so reminders the phone dropped come back. Android restores them after a restart or update. A force-stopped app gets no alarms until it is opened again, which is why Plan › Reminders offers Android's background permission and the maker's auto-start screen (vivo, iQOO, OPPO, realme, Xiaomi, Huawei, OnePlus) through the `eidos/system` channel in MainActivity.

## Intro and motion (`lib/ui/intro.dart`, `lib/ui/shell.dart`)

The intro is drawn, not played. Its pictures (`assets/intro/`) were cut from the reference video's frames: the finished mark, its glow, the light wash, the name and each letter (sharp and soft), and the Greek word. `reveal.png` is a timing map: for every pixel of the mark it holds the frame (1/30 s) at which that pixel first appeared in the reference, so the face draws itself in the reference's order. On the phone `StrokeReveal` sorts the mark's pixels by that frame once, then each frame sets only the pixels at the drawing front (alpha = (frame − T) / 2 + 0.5, a two-frame soft front) and uploads the drawing as an ordinary picture, one upload at a time. A GPU mask (a colour matrix with `BlendMode.dstIn`) was tried first: it drew correctly on the iPhone simulator but not on the Android emulator's renderer, so the drawing is done on the CPU, as in the approved preview, and every graphics engine only has to draw a picture. Pixels the reference never drew separately (the halo) arrive with the flare at 2.45 s; edge pixels next to a stroke arrive with it.

Each intro picture carries a 4-pixel transparent margin and is drawn clipped to its own area, because the Android emulator's software renderer leaves a faint line where a picture's rectangle ends; with the margin that edge falls outside the clip. The header's mark and name are separate pictures made at the header's size for 1x to 4x screens (`assets/header`).

Everything runs on one ticker in the 1080 × 2340 frame of the reference, scaled to cover the screen; all moments come from `IntroTimeline` (measured from the video). At 6 s the hand-off starts: the dark fades over 0.42 s, the mark and the name glide to the header's own images (`headerMarkKey`, `headerWordKey`, located on screen every frame) over 1.25 s, across on one easing and up and scale on another, and turn from white to the header's colour as the app shows through. The app is built under the intro from the start, so the header is in place; its parts enter on `introClock` (`IntroReveal`): rows from 0.8 s, a little apart, the tab bar from 0.75 s, the header actions at 0.95 s. Touches reach the app once the mark has landed. With reduce motion, or with the app lock on, the intro fades instead; the lock asks for Face ID or the fingerprint after it. Android and iOS launch screens are plain black (`tool/configure_native.py`), the intro's first frame.

The tabs sit side by side in a `PageView` with a softer spring. Each page fades and settles back 6 % as it leaves (`_Crossfade`), visited pages are kept alive, and the tab bar's dot and icon colours follow the fractional page. Segment rows scroll only themselves when a segment is chosen, so the pager never shifts. List edges fade with a gradient in the page colour (`EdgeFade`), sized by how far the list can still scroll each way; it adds no layer.

