# Deployment

Everything here can be done from a phone browser. You need:

- a **GitHub** account with this code in a repository (private is fine);
- a **Render** account (sign in with GitHub) for the server;
- an **Android 9 or newer** phone with Google Play services, signed in to a
  Google account, with a screen lock set — passkeys need all three.

The order matters, because each step produces something the next one needs:

1. Signing key → 2. Server → 3. APK → 4. Connect passkeys → 5. Install

## 1. Create the signing key (once, ever)

Android only lets an app update over an older copy signed with the same key,
and passkeys are tied to that key too. Make it once and keep it.

1. The repository must be **private** while you do this (the workflow refuses
   to run otherwise, because anyone can download artifacts from a public
   repository). Then: **Actions → Create signing key → Run workflow**. Type
   `MAKE A NEW KEY` in the box and run it.
2. Open the finished run. Its **Summary** shows an `EPISTO_ANDROID_CERT_SHA256=…`
   line — keep that page open.
3. Download the **episto-signing-key** artifact at the bottom of the run
   (it expires after a day). Open the zip in your Files app.
4. Go to **Settings → Secrets and variables → Actions → New repository secret**
   and create two secrets:
   - `EPISTO_KEYSTORE_B64` — paste the entire contents of `EPISTO_KEYSTORE_B64.txt`
   - `EPISTO_KEYSTORE_PASSWORD` — paste the contents of `EPISTO_KEYSTORE_PASSWORD.txt`
5. Save a copy of both files somewhere private (a password manager or a
   private cloud folder — **not** the repository), then delete the artifact
   from the run page.

If you ever lose them, you can make a new key, but everyone has to uninstall
the app, reinstall it and sign in with a recovery code.

## 2. Deploy the server

### Option A — try it for free

1. Render → **New → Blueprint** → choose this repository. Render reads
   `render.yaml` and proposes a web service called `episto`.
2. When it asks for values, paste the `EPISTO_ANDROID_CERT_SHA256` value from
   step 1. Leave the `LIVEKIT_*` values empty.
3. Apply. After a minute or two the service shows a URL like
   `https://episto-ab12.onrender.com`. Open it: you should see **EPISTO server
   is running** with a short setup checklist.

> **The free plan forgets everything.** Render wipes a free service's disk
> when it sleeps (after 15 minutes without traffic), restarts or redeploys.
> Accounts, chats and photos vanish, and your phone keeps a passkey for an
> account that no longer exists. Use it to see the app work, then move to
> option B. To clean up after a wipe, delete the old passkey from Google
> Password Manager (search for your server's address) before signing up again.

The server also needs about a minute to wake up after sleeping, so the app's
first attempt may say the server can't be reached. Wait and tap **Try again**.

### Option B — keep your data (paid)

On the same service in Render:

1. **Settings → Instance type → Starter** (US$7 a month at the time of writing).
2. **Disks → Add disk**: mount path `/var/data`, size 1 GB (US$0.25 a month).
3. **Environment** → add `EPISTO_DB_PATH` = `/var/data/episto.db` and
   `EPISTO_MEDIA_DIR` = `/var/data/media`, then save.

Check Render's pricing page for current prices.

### Choose the address before inviting anyone

Passkeys belong to the server's domain. If you later move to another address
(for example your own domain), existing passkeys stop working there and
everyone has to recover with a code. Pick the final address early. For a
custom domain, also set `EPISTO_RP_ID` (the bare domain) and
`EPISTO_PUBLIC_URL` (with `https://`).

## 3. Build the APK

1. Repository → **Settings → Secrets and variables → Actions → Variables
   tab → New repository variable**: `EPISTO_SERVER_URL` = your Render URL
   (no trailing slash). The app then starts with your server filled in. You
   can skip this and type the address in the app instead.
2. **Actions → Android APK → Run workflow** (it also runs on every push to
   `main` that changes `app/`). The first build takes about 10–15 minutes.
3. Open the run. The **Summary** shows the passkey fingerprint of this APK.
   It must match the one from step 1; if it says *Temporary signing key*, the
   secrets from step 1 are missing or misnamed.

If the build fails, open the red step and copy the error. The app was written
without being able to compile it here, so the first build may need a fix or
two — send the log to Claude.

## 4. Connect passkeys

If you entered `EPISTO_ANDROID_CERT_SHA256` in step 2 there is nothing to do.
Otherwise: Render → your service → **Environment** → add it → save (the
service restarts).

Check that it worked:

- `https://<your-server>/.well-known/assetlinks.json` lists `app.episto` and
  your fingerprint;
- the status page at `https://<your-server>/` shows **Passkeys for Android**
  as ready.

Google caches this file, so a change can take a little while to reach phones.

## 5. Install and sign up

1. On the run page, download **episto-apk** and open the zip.
2. Tap `app-release.apk`. Allow your browser or Files app to install apps
   when asked. Play Protect may warn about an unknown developer: choose
   **More details → Install anyway**.
3. Open EPISTO → **Create account with a passkey** → pick a username →
   confirm with your screen lock. Save the 10 recovery codes somewhere safe.

Without a server, tap **Get started**: EPISTO runs on the phone only, with
sample people, and keeps everything you do in its private storage. Nothing is
sent anywhere. Settings → Connect an EPISTO server switches to a real account
later.

## Troubleshooting

| Problem | What to check |
|---|---|
| Creating or using a passkey fails | Google account signed in, screen lock set, Google Play services up to date; `assetlinks.json` shows your fingerprint; the APK came from a run that used the permanent key. "Not linked to the server's domain" means the fingerprint or `assetlinks.json` is wrong or not picked up yet. |
| The app can't reach the server | Open the server URL in the browser. On the free plan, wait a minute for it to wake up, then tap **Try again**. |
| "App not installed" when updating | The new APK was signed with a different key (for example before you added the secrets). Uninstall, then install. |
| Account vanished | Free plan wipe — see option A. |
| Messages arrive only while the app is open | Expected: push notifications aren't built yet. |
| Calls say they aren't available | Expected: see below. |

## Calls (optional, not usable yet)

The server can ring people and hand out LiveKit tokens, but the app has no
calling client yet, so there is no reason to set this up today. When there
is: create a LiveKit project (LiveKit Cloud or your own server) and set
`LIVEKIT_URL`, `LIVEKIT_API_KEY` and `LIVEKIT_API_SECRET` on the server.

## Environment variables

| Variable | Default | Meaning |
|---|---|---|
| `EPISTO_ANDROID_CERT_SHA256` | — | Fingerprint(s) of the APK signing key, comma-separated. Enables `assetlinks.json` and the Android passkey origin. |
| `EPISTO_ANDROID_PACKAGE` | `app.episto` when a fingerprint is set | Android application ID |
| `EPISTO_RP_ID` | Render hostname, else `localhost` | Passkey domain. Never change it once people have signed up. |
| `EPISTO_PUBLIC_URL` | Render URL, else `http://<rp id>:<port>` | Used in invitation links |
| `EPISTO_ORIGINS` | the public URL | Extra web origins allowed for passkeys (the Android origin is added automatically) |
| `EPISTO_ALLOW_DEV_PLAINTEXT` | `false` | Accept the development message format. **Messages are not end-to-end encrypted while this is on.** Refused when `NODE_ENV=production`. |
| `EPISTO_DB_PATH` | `./data/episto.db` | SQLite database file |
| `EPISTO_MEDIA_DIR` | `./data/media` | Uploaded files |
| `EPISTO_CLIENT_IP_HEADER` | — | Header the proxy sets with the visitor's address (Render: `true-client-ip`) |
| `EPISTO_TRUST_PROXY` | `false` | Otherwise use the last `X-Forwarded-For` entry |
| `EPISTO_SESSION_TTL_DAYS` | `90` | Session lifetime |
| `EPISTO_LOG_LEVEL` | `info` | `debug` adds one line per request (route pattern, status, time) |
| `LIVEKIT_URL`, `LIVEKIT_API_KEY`, `LIVEKIT_API_SECRET` | — | Calls |
| `PORT`, `HOST` | `8080`, `0.0.0.0` | |
| `NODE_ENV` | `development` | Set `production` only once the MLS client ships |

## Other hosts

`server/Dockerfile` runs anywhere that runs containers (Railway, Fly.io,
Koyeb, a VPS). Mount a persistent volume at `/data`, set the variables above,
and put HTTPS in front — passkeys require it. Run exactly one instance
([ADR 0004](adr/0004-sqlite-single-node.md)).

## Local development

```sh
cd server
npm test        # the whole suite
npm run dev     # http://localhost:8080, development message format allowed
```

From the Android emulator the host machine is `http://10.0.2.2:8080`, which
the app accepts. Passkeys need a real HTTPS domain, so test them against a
deployed server.
