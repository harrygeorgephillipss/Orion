# EIDOS master brief: where each part stands

Status words:

* **Built**: the code exists in this repository (app) and/or the web edition.
* **Needs access**: blocked by an account, credential or hardware EIDOS cannot create for you.
* **Next**: planned, not built yet.

"Built" never means "tested on a phone". What has run where is in [TESTING.md](TESTING.md).

## App 0.3.0 (7 Dec 2026)

| Request | App (Android + iOS) | Web edition | Notes |
|---|---|---|---|
| Intro when the app starts, drawn as an interface (not a video), animated the way the reference video is, with no skip | Built | No | Drawn live from the reference's measured timings; the drawing order of every pixel comes from the video. See MODULES.md › Intro. |
| After the intro, the mark and the name move smoothly to where they sit in the header | Built | No | Separate easings across and up, so the path curves; the app settles in around them. |
| Side swipe opens the next tab, smoothly, with fades | Built | No | Soft page settle, crossfade between neighbouring tabs, sliding dot in the tab bar. |
| Fade at the edges when scrolling up or down | Built | No | Top and bottom edges of every list. |
| Remove the AI talk-back | Removed | Removed | Spoken notes (speech to text) stay. |

## Phase 2 (app 0.2.0 and web edition 2.0)

| Brief item | App (Android + iOS) | Web edition | Notes |
|---|---|---|---|
| Minimal UI: no ripples, boxes or selection pills; smooth motion | Built | Built | Selection is the accent colour plus a dot. Motion is transform and opacity only, one ease (`kEase`). |
| HOME: greeting, date and time, priorities, upcoming, recent notes and recordings, projects, journal and music shortcuts, AI status, quick capture | Built | Built | Customize Home: show, hide and reorder widgets. |
| VAULT: notes, files, links, collections, tags, favorites, pinning, recently opened, version history, originals kept | Built | Built | Files keep the original bytes; the app can save a copy back out. PDF preview inside the app: Next. |
| VAULT: Markdown | Next | Built (preview) | The app stores Markdown as plain text. |
| Knowledge graph (links, backlinks, shared tags, project membership) | Built | Built | "Connections" on every item. |
| VOICE STUDIO: record, pause and resume, playback, titles, timestamps, transcript, summary, task extraction, project linking | Built | Built (spoken notes and uploads) | The app transcribes spoken notes live with the phone's speech service. Transcribing an existing recording, speaker labels and trimming: Next. |
| VISUAL DIARY | Built (0.1) | Built | |
| JOURNAL: daily page, optional mood, prompts, milestones, tags, calendar, Claude reflections kept beside the entry and never rewriting it | Built | Built | Attachments are in the web edition; the app can attach voice notes. Mood can be switched off. |
| PLANNER: tasks, subtasks, priorities, deadlines, reminders, repeating tasks, habits, calendar, daily view, weekly review | Built | Built | Claude never schedules on its own: tasks it adds have no reminder, and a date only when the item states one. |
| CREATIVE STUDIO: poetry, stories, scripts, open mic, recitation, performance notes, versions, originals intact | Built | Built | "Suggest a tighter version" only replaces text after you tap Use; the original stays in history. |
| PROJECTS: goals, milestones, tasks, inventory, resources, notes, related projects | Built | Built | Starts empty; the earlier example projects were removed at Harry's request. |
| SOUND: local files only: library, artists, albums, playlists, favorites, recent, play controls, shuffle, repeat | Built | Built | Streaming services removed at Harry's request (7 Dec 2026). Listening history comes only from what is played in EIDOS. |
| CLAUDE organizer pipeline: capture, save, queue, permission check, Claude, validation, update, activity log with undo | Built | Built | Runs on the device: synced data is end-to-end encrypted, so the server cannot read it. Retries with backoff, waits offline, never runs on items open in an editor. |
| Permission modes: Read, Suggest, Automatic (default), Execute | Built | Built | Delete, overwrite, share, send and security changes always ask. |
| Intelligence screen: status, suggestions, chat with retrieval, activity log | Built | Built | |
| Talk with Claude (voice conversation) | Removed | Removed | Removed at Harry's request (7 Dec 2026). Claude is reached by writing. Spoken notes in Voice Studio stay: they only turn speech into text. |
| No preset prompts | Built | Built | Journal prompts and preset Claude actions removed. "Ask Claude" takes your own words; your standing instructions start empty. |
| Pictures in notes; profile photo | Built | Built | Choose a picture or take one. |
| IDENTITY dossier with per-section Claude switches | Built | Built | Birth, family, schools and other names start empty for Harry to fill in. Nothing is inferred. |
| Restricted wellbeing section | Built | Built | App: behind biometrics. Web: encrypted with the Private passphrase. Never in search, never organized, used in a chat only when switched on there. |
| CLOUD: local-first, user-owned, encrypted sync, version history, conflicts, recovery | Built (0.1) | Claude account storage | |
| No API keys in the app | Built | Not applicable | Keys live in the Supabase function or in the phone's secure storage, typed in by you. |
| Remote push notifications | Needs access | Not applicable | Firebase project and Apple Developer Program. |
| iPhone install | Needs access | Works in the Claude app | Apple Developer Program, or a Mac with Xcode for personal installs. |

## Phase 3 (next)

* Transcribe existing recordings, and speaker labels.
* PDF and document preview inside the app.
* Markdown rendering in the app.
* Home-screen widgets on Android and iOS.
* Streaming services once credentials exist.
* A real-device test pass on an Android phone and an iPhone.
