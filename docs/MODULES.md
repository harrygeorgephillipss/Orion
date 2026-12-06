# EIDOS modules

Version 0.1 was designed around Harry without a written brief. Version 0.2 follows his EIDOS master brief; [PHASES.md](PHASES.md) maps each item of it to what is built. The look is minimal and dark: no ripples or highlight boxes, selection shown by colour and a small dot, and smooth transform-and-opacity motion.

Navigation: **Home · Vault (All, Notes, Files, Links, Private) · Create (Journal, Voice, Visual, Creative) · Plan (Today, Tasks, Habits, Projects, Calendar) · SOUND**, with Search, Intelligence and You on every tab.

Every module stores its data as versioned, encrypted records (see ARCHITECTURE.md), so each one syncs, searches, keeps history and can be recovered in the same way.

## Home
Greeting (the name from Identity), date and time, quick capture (Note, Voice, Photo, Task), then widgets: today's priorities, upcoming tasks, journal, active projects, recent Vault items, recent recordings, music and Claude's status. Customize Home hides and reorders them.

## Files and links · `doc`, `link`
Files are copied into EIDOS unchanged and sync encrypted; images and text files preview, everything can be saved back out. Links open in the browser or app that owns them. Every Vault item has tags, a collection, a project, favorite and pin, and a **Connections** list: its project, items it links, items linking to it, where it came from, and items sharing a tag.

## Notes · `note`
Title, body, comma-separated tags, pin. Autosaves while typing. Pinned notes stay on top. An empty new note is discarded when you leave it.

## Vault · `vault`
The same editor, but opening the Vault needs biometrics or the device passcode (Face ID / Touch ID on iPhone, fingerprint or face unlock on Android). It stays open for five minutes after its last use. Vault items never appear in global search. If the device has no screen lock, the Vault stays closed and explains why.

## Journal · `journal`
One entry per day (`date` = yyyy-MM-dd), an optional mood (can be switched off), a tappable prompt that cycles through English and Hinglish prompts, a free-writing body, milestone, tags and what you were listening to. "Reflect" gives a short reflection plus one question; you can keep it beside the entry. It never rewrites, diagnoses or advises.

## Voice Studio · `voice`
A record button with pause and resume, a live level and a timer; nothing records unless you start it. Recordings are AAC in .m4a at 128 kbps / 44.1 kHz, a format that plays natively on both platforms. "Speak a note" transcribes live with the phone's own speech service and keeps only the text. Each voice note opens to playback, a transcript, "Summary and tasks", "Add to today's journal", tags and project. Recordings sync as encrypted files.

## Visual Diary · `visual`
Take a photo, pick one from the library, or record a video of up to 60 seconds, each with a caption. The grid shows thumbnails. The viewer has pinch-zoom for photos and a player for videos. Media sync encrypted. Files over 45 MB stay on the device that made them.

## Planner · `task`
Tasks have a title, notes, an optional date and time, and an optional reminder. They are grouped as Overdue, Today, Upcoming, Anytime and Done. Reminders are local notifications. After each sync, every device re-schedules the reminders for synced tasks, so a task added on one phone also reminds on the other.

## Projects · `project`
Name, status (Idea, Active, Paused, Done, Archived), description, goals, milestones with progress, tasks, inventory, resources, notes, tags and related projects. ORION (with its hardware inventory and roadmap), FIREX (archived, separate) and Auralis (idea) are there from the start. 0.1 aspirations are copied into projects.

## Habits · `habit`
Small daily things with a round check, a streak and the last fourteen days as dots. No scores.

## Calendar and Today
Today groups overdue, due-today and high-priority tasks with today's habits; Weekly review asks Claude for a short look back you can save to the Vault. Calendar shows a month with dots for tasks and journal pages.

## Intelligence · `activity`, `settings`
Claude organizes new items in the background (see ARCHITECTURE.md › Claude organizer). Modes: Read, Suggest, Automatic (default), Execute. Suggestions wait for Apply; every change is logged with Undo; Claude can be paused; journal entries are organized only if allowed.

## Wellbeing · `wellbeing`
A restricted page behind biometrics. Never searched, organized or included in identity context; added to one conversation only when switched on there.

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
