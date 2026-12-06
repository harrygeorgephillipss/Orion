# EIDOS modules

There was no written brief, so these modules were designed around Harry. He writes poems, diary pages and Hinglish stories, narrates *Hey Diary* reels, and lives with music. He builds things like ORION and several music apps, and has a wide curiosity: dance, skating, guitar. He studies in Kerala and has lived in several states. The design follows his taste: minimal, dark, premium.

Every module stores its data as versioned, encrypted records (see ARCHITECTURE.md), so each one syncs, searches, keeps history and can be recovered in the same way.

## Home
Greeting (uses the name from Identity), date, today's journal page with a prompt, tasks due today (tick them off in place), the next milestone of an aspiration, quick capture (Note, Voice, Photo, Task), a sync status chip, search, and a grid of all thirteen modules.

## Notes · `note`
Title, body, comma-separated tags, pin. Autosaves while typing. Pinned notes stay on top. An empty new note is discarded when you leave it.

## Vault · `vault`
The same editor, but opening the Vault needs biometrics or the device passcode (Face ID / Touch ID on iPhone, fingerprint or face unlock on Android). It stays open for five minutes after its last use. Vault items never appear in global search. If the device has no screen lock, the Vault stays closed and explains why.

## Journal · `journal`
One entry per day (`date` = yyyy-MM-dd), five moods (Heavy, Low, Okay, Good, Bright), a tappable prompt that cycles through English and Hinglish prompts, and a free-writing body. "Reflect with Claude" gives a short reflection plus one question. It never diagnoses or advises.

## Voice Studio · `voice`
One big record button with a live level meter and timer. Recordings are AAC in .m4a at 128 kbps / 44.1 kHz, a format that plays natively on both platforms. You can play, rename, view history, or move a recording to trash. Recordings sync as encrypted files.

## Visual Diary · `visual`
Take a photo, pick one from the library, or record a video of up to 60 seconds, each with a caption. The grid shows thumbnails. The viewer has pinch-zoom for photos and a player for videos. Media sync encrypted. Files over 45 MB stay on the device that made them.

## Planner · `task`
Tasks have a title, notes, an optional date and time, and an optional reminder. They are grouped as Overdue, Today, Upcoming, Anytime and Done. Reminders are local notifications. After each sync, every device re-schedules the reminders for synced tasks, so a task added on one phone also reminds on the other.

## Aspirations · `aspiration`
Each aspiration has a goal, why it matters, a target date and milestones. A progress bar uses the brass accent. "Ask Claude" suggests five milestones you can add in one tap.

## Creative Studio · `creation`
Pieces are tagged Poem, Story, Lyrics or Script, with word count and read-aloud time. The Claude second reader offers four tools:

* **Honest read:** what lands, what's weak, and one edit to try.
* **Rhymes:** English and Hinglish rhymes.
* **Tighten:** a tightened version. Using it keeps the old version in history.
* **Teaser:** a teaser line, a caption and hashtags.

**Reel beats** splits a piece into timed narration beats, with an adjustable pace and a 30, 60 or 90 second fit check. The **teleprompter** highlights each beat in turn at the chosen speed.

## SOUND · `track`
Your own audio library. Import files, play them, use the queue, seek and skip, and tag tracks by title, artist and mood. Tracks sync encrypted, so the library follows you to every device. Streaming services (Spotify, Apple Music) are a later phase. They need developer credentials and their own licence terms.

## Claude · `chat`
"Ask Claude" chat. Conversations are saved and synced, and a switch controls whether your Identity is used. Claude is also built into Journal, Aspirations and Creative Studio. It reaches Claude in one of two ways:

* **Cloud:** through the Supabase Edge Function, which holds the key server-side and applies a daily cap.
* **Direct:** with your own API key, held in Keychain or Keystore.

## Identity · `identity` (one fixed id on every device)
Name, about, languages, places lived, values, threads and interests, and what you're working on. Claude sees these only when "Let Claude use this" is on.

## Cloud sync
A three-step setup:

1. Connect your Supabase project.
2. Sign in with a 6-digit email code.
3. Set a sync passphrase, or enter it on additional devices.

The screen then shows status, last sync, items waiting to sync, a "Sync now" button and sign-out. The You tab has **Recovery** (trash and conflict copies) and **Version history** on every item.

## Moving data from the web edition
**You › Import from the web edition** reads a backup file downloaded from EIDOS on Claude. Notes, journal pages, tasks, aspirations, creative pieces, conversations and identity come across with the same ids, so importing twice doesn't duplicate anything, and newer copies win. Spoken voice notes become notes tagged `voice`. Vault items stay in the web edition, because they are locked with the web Vault passphrase. So do photos, videos, music and recordings, because the files live in the web edition's storage.

## Search
One search across every module except Identity, and the Vault unless it's open. Every word must match. Title matches rank highest, then tags, then the number of matches, with a small boost for recent items. Supports `#tag` and `in:journal`, and has type filter chips.
