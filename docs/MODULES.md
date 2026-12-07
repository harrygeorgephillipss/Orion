# EIDOS modules

Version 0.1 was designed around Harry without a written brief. Version 0.2 follows his EIDOS master brief; [PHASES.md](PHASES.md) maps each item of it to what is built. The look is minimal and dark: no ripples or highlight boxes, selection shown by colour and a small dot, and smooth transform-and-opacity motion.

Navigation: **Home · Vault (All, Notes, Files, Links, Private) · Create (Journal, Voice, Visual, Creative) · Plan (Today, Reminders, Tasks, Habits, Projects, Calendar) · SOUND**. One header serves every tab: the mark and name, sync status, Search, Intelligence and You. Swipe sideways anywhere to move between tabs: the page follows your finger, settles softly on the next tab, and the two crossfade as they pass. The tab bar shows icons only, grey at rest; the current one lights up and a dot under it slides with the page. Back returns to Home before it leaves the app. Lists soften at their top and bottom edges while you scroll.

## Intro
EIDOS opens with its intro, drawn live rather than played as a video, and following the reference animation move for move: a point of light swells at the crescent's tail and travels round drawing it, the face draws itself stroke by stroke in the reference's order, the lines flare and settle as the picture rises, the letters rise out of soft focus, then the rule opens and the Greek word rises under it. There is no skip. After six seconds the mark and the name glide into the header (across and up on separate easings, so the path curves) while the rest of the app settles in around them, row by row. The phone's launch screen is plain black so nothing flashes before it. With the phone's reduce-motion setting the intro shows the finished picture briefly and fades; with the app lock on it fades to the lock screen, and Face ID or the fingerprint is asked for after it. **You › Appearance › Play the intro when EIDOS opens** switches it off.

Every module stores its data as versioned, encrypted records (see ARCHITECTURE.md), so each one syncs, searches, keeps history and can be recovered in the same way.

## Home
Greeting (the name from Identity), date and time, quick capture (Note, Voice, Photo, Task, each a thin grey ring), then widgets: today's priorities, upcoming tasks, journal, active projects, recent Vault items, recent recordings, music and Claude's status. Customize Home hides and reorders them.

## Files and links · `doc`, `link`
Files are copied into EIDOS unchanged and sync encrypted; images and text files preview, everything can be saved back out. Links open in the browser or app that owns them. Every Vault item has tags, a collection, a project, favorite and pin, and a **Connections** list: its project, items it links, items linking to it, where it came from, and items sharing a tag.

## Notes · `note`
Title, body, comma-separated tags, pin. Autosaves while typing. Pinned notes stay on top. An empty new note is discarded when you leave it.

## Vault · `vault`
The same editor, but opening the Vault needs biometrics or the device passcode (Face ID / Touch ID on iPhone, fingerprint or face unlock on Android). It stays open for five minutes after its last use. Vault items never appear in global search. If the device has no screen lock, the Vault stays closed and explains why.

## Journal · `journal`
One entry per day (`date` = yyyy-MM-dd), an optional mood (can be switched off), a free-writing body with no preset prompts, milestone, tags and what you were listening to. "Ask Claude" takes your own question; you can keep the reply beside the entry. Your words are never rewritten.

## Voice Studio · `voice`
A record button with pause and resume, a live level and a timer; nothing records unless you start it. Recordings are AAC in .m4a at 128 kbps / 44.1 kHz, a format that plays natively on both platforms. "Speak a note" transcribes live with the phone's own speech service and keeps only the text. Each voice note opens to playback, a transcript, "Summary and tasks", "Add to today's journal", tags and project. Recordings sync as encrypted files.

## Visual Diary · `visual`
Take a photo, pick one from the library, or record a video of up to 60 seconds, each with a caption. The grid shows thumbnails. The viewer has pinch-zoom for photos and a player for videos. Media sync encrypted. Files over 45 MB stay on the device that made them.

## Planner · `task`
Tasks have a title, notes, an optional date and time, and an optional reminder. They are grouped as Overdue, Today, Upcoming, Anytime and Done. Reminders are local notifications. After each sync, every device re-schedules the reminders for synced tasks, so a task added on one phone also reminds on the other.

## Projects · `project`
Name, status (Idea, Active, Paused, Done, Archived), description, goals, milestones with progress, tasks, inventory, resources, notes, tags and related projects. Projects start empty. 0.1 aspirations are copied into projects.

## Habits · `habit`
Small daily things with a round check, a streak and the last fourteen days as dots. No scores.

## Calendar and Today
Today groups overdue, due-today and high-priority tasks with today's habits; Weekly review asks Claude for a short look back you can save to the Vault. Calendar shows a month with dots for tasks and journal pages.

## Intelligence · `activity`, `settings`
Claude organizes new items in the background (see ARCHITECTURE.md › Claude organizer). Modes: Read, Suggest, Automatic (default), Execute. Suggestions wait for Apply; every change is logged with Undo; Claude can be paused; journal entries are organized only if allowed.

## Wellbeing · `wellbeing`
A restricted page behind biometrics. Never searched, organized or included in identity context; added to one conversation only when switched on there.

## Creative Studio · `creation`
Pieces are tagged Poem, Story, Lyrics or Script, with word count and read-aloud time. **Ask Claude** takes your own question about the piece; there are no preset tools. An answer can be copied into the piece, and the old text stays in version history.

**Reel beats** splits a piece into timed narration beats, with an adjustable pace and a 30, 60 or 90 second fit check. The **teleprompter** highlights each beat in turn at the chosen speed.

## SOUND · `track`
Your own audio library. Import files, play them, use the queue, seek and skip, and tag tracks by title, artist and mood. Tracks sync encrypted, so the library follows you to every device. SOUND uses your local files only; there are no streaming services.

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
