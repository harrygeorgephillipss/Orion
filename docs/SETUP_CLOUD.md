# Setting up EIDOS Cloud (Supabase) and Claude

Everything works offline on one device without this. Cloud setup adds sync between your Android and iOS devices, and lets Claude run without a key on the phone.

## 1. Create the project (once, about 10 minutes)

1. Sign up at supabase.com (the free tier is enough to start) and create a project. Pick a region near India, such as Mumbai if offered.
2. Open **SQL editor** and run the whole of `supabase/migrations/0001_eidos.sql`. It creates the tables, row-level security, the `media` storage bucket and the Claude usage cap.
3. **Authentication › Providers › Email:** keep Email enabled.
4. **Authentication › Email Templates › Magic Link:** make sure the email includes the code, for example `Your EIDOS code is {{ .Token }}`. EIDOS signs in with that 6-digit code, so no deep links are needed.
5. **Project Settings › API:** copy the **Project URL** and the **anon public key**. These are safe to put in the app. The service-role key is not: never put it anywhere in EIDOS.

The free tier's built-in email sender allows only a few emails per hour. If codes stop arriving, wait, or connect your own SMTP under Authentication › SMTP.

## 2. Connect each device

In EIDOS: **You › Cloud sync**.

1. Paste the URL and anon key, then tap **Connect**. If it asks, restart the app.
2. Enter your email and tap **Send code**, then enter the code.
3. On the **first** device, choose a sync passphrase of at least 10 characters. On **every other** device, enter the same passphrase.

Write the passphrase down. It is the only way to decrypt your synced data, and nobody can reset it.

Optional: add `SUPABASE_URL` and `SUPABASE_ANON_KEY` as GitHub repository secrets. CI will build them into the APK and IPA, which skips step 1 on every device.

## 3. Claude through the cloud (recommended)

The Anthropic API key then stays on the server, never on a phone.

```bash
npm i -g supabase            # or: brew install supabase/tap/supabase
supabase login
supabase link --project-ref <your-project-ref>
supabase secrets set ANTHROPIC_API_KEY=sk-ant-...
supabase secrets set DAILY_LIMIT=60          # optional, Claude calls per person per day
supabase functions deploy claude
```

No computer? You can create the function in the Supabase dashboard under **Edge Functions › Deploy a new function**: paste `supabase/functions/claude/index.ts`, then add the secrets under **Edge Functions › Secrets**.

In EIDOS, **You › Claude** set to **Auto** uses the cloud once you're signed in. **Direct** uses a key saved on that device instead.

Claude API usage is billed to your Anthropic account. The daily cap protects against surprises.
