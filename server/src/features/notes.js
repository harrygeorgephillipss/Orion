// Notes: short updates (≤ 120 characters) shown in a compact tray at the top
// of Chats. One live Note per person; replies become private messages.
import { randomId } from '../lib/security.js';
import { badRequest, notFound, forbidden } from '../lib/errors.js';
import { str, oneOf, bool, httpsUrl } from '../lib/validate.js';
import { audienceAllows, accountsById } from './graph.js';

const AUDIENCES = ['everyone', 'connections', 'close_friends', 'list'];
const PROMPTS = ['listening', 'reading', 'watching', 'working_on', 'feeling', 'thinking'];
const NOTE_TTL_MS = 24 * 3_600_000;

function noteDto(n, viewerId) {
  return {
    id: n.id,
    ownerId: n.owner_id,
    text: n.text,
    emoji: n.emoji,
    link: n.link,
    prompt: n.prompt,
    pinned: !!n.pinned,
    audience: n.owner_id === viewerId ? n.audience : n.audience === 'close_friends' ? 'close_friends' : 'shared',
    createdAt: n.created_at,
    editedAt: n.edited_at,
    expiresAt: n.expires_at,
  };
}

function live(n, now) {
  return !n.deleted_at && (n.expires_at === null || n.expires_at > now);
}

function canSee(db, viewerId, n) {
  return audienceAllows(db, { viewerId, ownerId: n.owner_id, audience: n.audience, listId: n.audience_list_id });
}

export function registerNoteRoutes(router, { db, hub }) {
  router.post('/v1/notes', (ctx) => {
    const me = ctx.auth.accountId;
    const b = ctx.body;
    const text = str(b, 'text', { min: 1, max: 120 });
    const emoji = str(b, 'emoji', { optional: true, max: 16 });
    const link = b.link ? httpsUrl(b.link, 'link') : null;
    const prompt = oneOf(b, 'prompt', PROMPTS, { optional: true });
    const audience = oneOf(b, 'audience', AUDIENCES, { optional: true, fallback: 'connections' });
    let listId = null;
    if (audience === 'list') {
      listId = str(b, 'listId', { max: 64 });
      if (!db.one('SELECT 1 FROM audience_lists WHERE id = ? AND owner_id = ?', listId, me)) throw badRequest('invalid_field', 'Unknown list', { field: 'listId' });
    }
    const expires = bool(b, 'expires', { fallback: true });
    const pinned = bool(b, 'pinned', { fallback: false });
    const id = randomId();
    db.tx(() => {
      // Posting a new Note replaces the previous live one.
      db.run('UPDATE notes SET deleted_at = ? WHERE owner_id = ? AND deleted_at IS NULL AND pinned = 0', ctx.now, me);
      if (pinned) db.run('UPDATE notes SET pinned = 0 WHERE owner_id = ?', me);
      db.run(
        `INSERT INTO notes (id, owner_id, text, emoji, link, prompt, audience, audience_list_id, pinned, created_at, expires_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        id, me, text, emoji, link, prompt, audience, listId, pinned, ctx.now, expires && !pinned ? ctx.now + NOTE_TTL_MS : null,
      );
    });
    return { status: 201, body: { note: noteDto(db.one('SELECT * FROM notes WHERE id = ?', id), me) } };
  }, { rate: { key: 'note-create', limit: 30, windowMs: 3_600_000, by: 'account' } });

  router.get('/v1/notes/tray', (ctx) => {
    const me = ctx.auth.accountId;
    const rows = db.all(
      `SELECT n.* FROM notes n
        WHERE n.deleted_at IS NULL AND (n.expires_at IS NULL OR n.expires_at > ?)
          AND (n.owner_id = ? OR n.owner_id IN (SELECT other_id FROM connections WHERE account_id = ?)
               OR n.owner_id IN (SELECT followee_id FROM follows WHERE follower_id = ?))
          AND n.owner_id NOT IN (SELECT muted_id FROM mutes WHERE account_id = ? AND notes = 1)
        ORDER BY n.created_at DESC`,
      ctx.now, me, me, me, me,
    );
    const latest = new Map();
    for (const n of rows) {
      if (latest.has(n.owner_id) || !canSee(db, me, n)) continue;
      latest.set(n.owner_id, n);
    }
    const people = accountsById(db, [...latest.keys()]);
    const items = [...latest.values()].map((n) => ({ owner: people.get(n.owner_id), isMe: n.owner_id === me, note: noteDto(n, me) }));
    items.sort((a, b) => (b.isMe - a.isMe) || (b.note.createdAt - a.note.createdAt));
    return { notes: items };
  });

  router.get('/v1/accounts/:id/notes', (ctx) => {
    const rows = db.all('SELECT * FROM notes WHERE owner_id = ? AND deleted_at IS NULL ORDER BY pinned DESC, created_at DESC LIMIT 5', ctx.params.id);
    return { notes: rows.filter((n) => live(n, ctx.now) && canSee(db, ctx.auth.accountId, n)).map((n) => noteDto(n, ctx.auth.accountId)) };
  });

  router.patch('/v1/notes/:id', (ctx) => {
    const n = db.one('SELECT * FROM notes WHERE id = ? AND owner_id = ? AND deleted_at IS NULL', ctx.params.id, ctx.auth.accountId);
    if (!n || !live(n, ctx.now)) throw notFound('Note not found');
    const b = ctx.body;
    const text = b.text !== undefined ? str(b, 'text', { min: 1, max: 120 }) : n.text;
    const emoji = b.emoji !== undefined ? str(b, 'emoji', { optional: true, max: 16 }) : n.emoji;
    const pinned = b.pinned !== undefined ? bool(b, 'pinned', { optional: false }) : !!n.pinned;
    db.tx(() => {
      if (pinned && !n.pinned) db.run('UPDATE notes SET pinned = 0 WHERE owner_id = ?', ctx.auth.accountId);
      db.run(
        'UPDATE notes SET text = ?, emoji = ?, pinned = ?, edited_at = ?, expires_at = ? WHERE id = ?',
        text, emoji, pinned, ctx.now, pinned ? null : n.expires_at ?? null, n.id,
      );
    });
    return { note: noteDto(db.one('SELECT * FROM notes WHERE id = ?', n.id), ctx.auth.accountId) };
  });

  router.delete('/v1/notes/:id', (ctx) => {
    const r = db.run('UPDATE notes SET deleted_at = ? WHERE id = ? AND owner_id = ? AND deleted_at IS NULL', ctx.now, ctx.params.id, ctx.auth.accountId);
    if (!r.changes) throw notFound('Note not found');
    return { ok: true };
  });

  // Replying turns into a private message: returns who to message.
  router.post('/v1/notes/:id/reply-target', (ctx) => {
    const n = db.one('SELECT * FROM notes WHERE id = ?', ctx.params.id);
    if (!n || !live(n, ctx.now) || !canSee(db, ctx.auth.accountId, n)) throw notFound('Note not found');
    if (n.owner_id === ctx.auth.accountId) throw forbidden('You cannot reply to your own Note');
    return { accountId: n.owner_id, noteId: n.id };
  });
}
