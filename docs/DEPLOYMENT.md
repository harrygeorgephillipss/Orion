# Deployment

EPISTO needs one server that everyone's app talks to. The recommended way is
**Cloudflare's free Workers plan**: the server runs there as one SQLite
Durable Object, keeps its data across deploys and restarts, and never goes to
sleep. Everything below can be done from a phone browser.

You need:

- a **GitHub** account with this code in a repository (this one);
- a free **Cloudflare** account;
- **Android 9 or newer** phones. Passkeys additionally need Google Play
  services, a Google account and a screen lock; phones without them sign up
  with a device key instead (see [SECURITY.md → Device keys](SECURITY.md#device-keys)).

## 1. Deploy the server on Cloudflare (free)

1. Sign up at **dash.cloudflare.com** (email and password; no card needed for
   the free plan) and confirm your email.
2. In the dashboard: **Workers & Pages → Create → Import a repository**
   (it may say *Connect to Git*). Choose **GitHub**, allow Cloudflare to
   read the repository, and pick this one.
3. Fill in:
   - **Project / Worker name:** `episto` (it must match `name` in
     `server/wrangler.jsonc`);
   - **Production branch:** the branch with EPISTO (`episto`);
   - **Root directory** (under *Advanced* or *Build settings*): `server`;
   - **Build command:** leave empty;
   - **Deploy command:** `npx wrangler deploy` (the default).
   If Cloudflare asks you to choose a `workers.dev` subdomain, pick something
   short — it becomes part of the address and can't easily change later.
4. **Deploy.** After a minute or two the build shows *Success* and the
   address: `https://episto.<your-subdomain>.workers.dev`. Open it: you
   should see **EPISTO server is running**.
5. Put the address in `deploy/server-url.txt` and push. That runs the
   **Live server check** workflow (two throwaway accounts chat, send an
   attachment and are deleted again) and builds the APK with the address
   built in.

From then on every push to the production branch that changes `server/`
redeploys automatically. Data is kept.

### What the free plan gives

| | Free plan (December 2026) | What happens past it |
|---|---|---|
| Requests | 100,000 a day (API calls, WebSocket messages and the cleanup alarm all count) | Requests fail until 00:00 UTC |
| Storage | 5 GB in total (accounts, messages, attachments) | Uploads and writes fail |
| Uploads | 50 MB per attachment (`EPISTO_MAX_UPLOAD_MB`) | The app says the file is too big |

A group of friends stays far below these. Chat attachments are deleted from
the server after 30 days, and view-once ones as soon as everyone has opened
them, which keeps storage small. Check Cloudflare's pricing page for current
limits; the Workers Paid plan (US$5 a month at the time of writing) lifts them.

Cloudflare's SQLite storage also keeps 30 days of point-in-time history.
Restoring from it takes a small code change (the Durable Object's bookmark
API); EPISTO has no restore button.

### The address is permanent

Passkeys belong to the server's address. If you later move to another one
(for example your own domain), passkeys made for the old address stop
working and people sign in again with a recovery code. Pick the subdomain
before inviting anyone. For a custom domain, add it to the Worker in
Cloudflare and set `EPISTO_RP_ID` (the bare domain) and `EPISTO_PUBLIC_URL`
(with `https://`) as variables in `server/wrangler.jsonc`.

## 2. The signing key

Android only lets an app update over an older copy signed with the same key,
and passkeys are tied to that key too (`/.well-known/assetlinks.json` lists
its SHA-256, set as `EPISTO_ANDROID_CERT_SHA256` in `server/wrangler.jsonc`).

EPISTO's key was made once and given to the owner as two files (a `.p12`
keystore and a text file with its password and SHA-256). Keep both private.
CI builds are signed with a temporary key; the APK people install is the CI
build re-signed with the real key on a trusted machine:

```sh
EPISTO_KEYSTORE_PASSWORD=… python3 app/tool/apk_sign.py sign EPISTO.apk EPISTO-signed.apk episto-release.p12
python3 app/tool/apk_sign.py verify EPISTO-signed.apk
```

Alternatively, store the key as repository secrets (`EPISTO_KEYSTORE_B64`,
`EPISTO_KEYSTORE_PASSWORD`) and CI signs with it directly; see
`.github/workflows/signing-key.yml`. Never commit the key.

If the key is ever lost, a new one means everyone uninstalls, reinstalls and
signs in with a recovery code (and the new SHA-256 goes into `wrangler.jsonc`).

## 3. Build the APK

The **EPISTO · Android APK** workflow builds on every push that changes the
app. The server address built into the app comes from the run's input, else
the `EPISTO_SERVER_URL` repository variable, else `deploy/server-url.txt`.
Without one, the app asks for an address (or runs on the phone only).

The run publishes a pre-release with the APK (signed with CI's temporary key)
and checks it on an emulator: the release APK end to end, the on-phone
features, and two people chatting through the Cloudflare build of the server
running on the CI machine.

## 4. Install and sign up

1. Install the signed APK. Allow your browser or Files app to install apps;
   Play Protect may warn about an unknown developer: **More details →
   Install anyway**. An older EPISTO signed with another key must be
   uninstalled first.
2. Open EPISTO → **Create account** → choose a username → confirm with your
   screen lock (a passkey). If the phone can't make a passkey, EPISTO offers
   to go on with a device key; **Create without a passkey** does that
   directly.
3. Save the 10 recovery codes somewhere private. They are the way back in on
   a new phone (and the only way, for an account without a passkey).
4. Find friends in Discover by username or Episto ID, or share your link from
   your profile.

**Use EPISTO on this phone only** still runs EPISTO without a server, with
sample people, for trying it out.

## Troubleshooting

| Problem | What to check |
|---|---|
| The Cloudflare build fails | Open the build log. The Worker name must be `episto` and the root directory `server`. |
| Creating a passkey fails | Google account signed in, screen lock set, Google Play services up to date; `https://<server>/.well-known/assetlinks.json` lists `app.episto` and the key's SHA-256; the APK is signed with that key. Or go on without a passkey. |
| "App not installed" when updating | The new APK is signed with a different key. Uninstall, then install. |
| Messages arrive only while EPISTO is open | Expected: there are no push notifications yet. |
| Calls say they aren't available | Expected: see below. |
| "Too many requests" for everyone | The free plan's daily requests are used up; they reset at 00:00 UTC. |

## Calls (optional, not usable yet)

The server can ring people and hand out LiveKit tokens, but the app has no
calling client yet, so there is no reason to set this up today. When there
is: create a LiveKit project and set `LIVEKIT_URL`, `LIVEKIT_API_KEY` and
`LIVEKIT_API_SECRET` on the server (Cloudflare: Worker → Settings →
Variables and Secrets; the secret as a *Secret*).

## Other hosts (Node)

The same server runs on Node 22 or later with no dependencies
(`npm start`), keeping its SQLite database and media in files:

- **Render**: `render.yaml` is a Blueprint. The free plan wipes the disk
  whenever the service sleeps (after 15 minutes without traffic), restarts or
  redeploys, so accounts and chats vanish — only for a quick look. A paid
  instance with a disk keeps data: mount it at `/var/data` and set
  `EPISTO_DB_PATH=/var/data/episto.db`, `EPISTO_MEDIA_DIR=/var/data/media`.
- **Containers** (Railway, Fly.io, Koyeb, a VPS): `server/Dockerfile`. Mount
  a persistent volume at `/data` and put HTTPS in front (passkeys require it).

Run exactly one instance ([ADR 0004](adr/0004-sqlite-single-node.md)).

## Environment variables

On Cloudflare they are the `vars` in `server/wrangler.jsonc`; on Node,
environment variables.

| Variable | Default | Meaning |
|---|---|---|
| `EPISTO_ANDROID_CERT_SHA256` | — | SHA-256 of the APK signing key(s), comma-separated. Enables `assetlinks.json` and the Android passkey origin. |
| `EPISTO_ANDROID_PACKAGE` | `app.episto` when a fingerprint is set | Android application ID |
| `EPISTO_RP_ID` | Cloudflare: the address of the first request; Render: its hostname; else `localhost` | Passkey domain. Never change it once people have signed up. |
| `EPISTO_PUBLIC_URL` | as above | Used in invitation links |
| `EPISTO_ORIGINS` | the public URL | Extra web origins allowed for passkeys (the Android origin is added automatically) |
| `EPISTO_ALLOW_DEV_PLAINTEXT` | `false` | Accept the development message format. **Messages and attachments are not end-to-end encrypted while this is on: the server can read them.** The app has no MLS client yet, so EPISTO needs it on. Refused when `NODE_ENV=production`. |
| `EPISTO_ALLOW_DEVICE_KEYS` | `true` | Sign-up and sign-in with a device key for phones that can't make a passkey |
| `EPISTO_MAX_UPLOAD_MB` | — (Cloudflare: `50`) | Largest attachment |
| `EPISTO_RETENTION_INTERVAL_MS` | `60000` (Cloudflare: `300000`) | How often expired data is removed |
| `EPISTO_DB_PATH`, `EPISTO_MEDIA_DIR` | `./data/…` | Node only: database file and uploads folder |
| `EPISTO_CLIENT_IP_HEADER`, `EPISTO_TRUST_PROXY` | — | Node only, behind a proxy (Render: `true-client-ip`) |
| `EPISTO_SESSION_TTL_DAYS` | `90` | Session lifetime (phones with a device key renew quietly) |
| `EPISTO_LOG_LEVEL` | `info` | `debug` adds one line per request (route pattern, status, time) |
| `LIVEKIT_URL`, `LIVEKIT_API_KEY`, `LIVEKIT_API_SECRET` | — | Calls |
| `PORT`, `HOST` | `8080`, `0.0.0.0` | Node only |
| `NODE_ENV` | `development` | Set `production` only once the MLS client ships |

## Local development

```sh
cd server
npm test              # the whole suite on Node
npm run dev           # Node server on http://localhost:8080
npm install           # once, for wrangler
npm run worker:dev    # the Cloudflare build on http://localhost:8787
npm run worker:test   # the suite against it (start it with --var EPISTO_TEST_MODE:true)
node tool/smoke.mjs https://episto.<you>.workers.dev   # check a deployment
```

From the Android emulator the host machine is `http://10.0.2.2:<port>`; debug
builds may use plain HTTP to that address only. Passkeys need a real HTTPS
address, so test them against a deployed server.
