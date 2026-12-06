// EIDOS · Claude proxy (Supabase Edge Function).
// Keeps the Anthropic API key on the server. Only signed-in EIDOS users can
// call it, with a daily cap per person.
//
// Deploy:  supabase functions deploy claude
// Secrets: supabase secrets set ANTHROPIC_API_KEY=sk-ant-...
//          (optional) CLAUDE_MODEL=claude-sonnet-5-5  DAILY_LIMIT=60
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST" }, 405);

  const auth = req.headers.get("Authorization") ?? "";
  const supabase = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: auth } },
  });
  const { data: userData } = await supabase.auth.getUser();
  if (!userData?.user) return json({ error: "Sign in to EIDOS Cloud first." }, 401);

  const limit = Number(Deno.env.get("DAILY_LIMIT") ?? "60");
  const { data: allowed, error: quotaError } = await supabase.rpc("ai_take_quota", { p_limit: limit });
  if (quotaError) return json({ error: quotaError.message }, 500);
  if (!allowed) return json({ error: `Daily Claude limit (${limit}) reached. It resets tomorrow.` }, 429);

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid JSON" }, 400);
  }

  const messages = (Array.isArray(body.messages) ? body.messages : [])
    .filter((m: any) => (m?.role === "user" || m?.role === "assistant") && typeof m?.content === "string")
    .slice(-24)
    .map((m: any) => ({ role: m.role, content: String(m.content).slice(0, 20000) }));
  if (messages.length === 0 || messages[messages.length - 1].role !== "user") {
    return json({ error: "The last message must be from the user." }, 400);
  }

  const apiKey = Deno.env.get("ANTHROPIC_API_KEY");
  if (!apiKey) return json({ error: "ANTHROPIC_API_KEY is not set on the server." }, 500);

  const model = typeof body.model === "string" && body.model.length < 80
    ? body.model
    : (Deno.env.get("CLAUDE_MODEL") ?? "claude-sonnet-5-5");
  const maxTokens = Math.min(Math.max(Number(body.max_tokens) || 900, 16), 2000);
  const system = typeof body.system === "string" ? body.system.slice(0, 8000) : undefined;

  const r = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: {
      "x-api-key": apiKey,
      "anthropic-version": "2023-06-01",
      "content-type": "application/json",
    },
    body: JSON.stringify({ model, max_tokens: maxTokens, ...(system ? { system } : {}), messages }),
  });
  const out = await r.json().catch(() => ({}));
  if (!r.ok) return json({ error: out?.error?.message ?? `Claude returned ${r.status}` }, 502);

  const text = (out.content ?? [])
    .filter((b: any) => b?.type === "text")
    .map((b: any) => b.text)
    .join("");
  return json({ text });
});
