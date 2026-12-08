// Interest-based discovery. Signals used: interests the user explicitly
// selected, mutual connections and public Circle membership. Message
// contents are never used (and once the MLS client ships, the server
// can't read them at all).
import { normalizeEpistoId } from '../lib/security.js';
import { normalizeUsername } from '../lib/usernames.js';
import { badRequest } from '../lib/errors.js';
import { str } from '../lib/validate.js';
import { publicAccount, sharedInterests, isBlockedEither } from './graph.js';
import { relationship } from './profiles.js';
import { normalizeInterest } from './profiles.js';

export function registerDiscoverRoutes(router, { db }) {
  router.get('/v1/discover/search', (ctx) => {
    const me = ctx.auth.accountId;
    const q = String(ctx.query.get('q') || '').trim();
    if (q.length < 2) throw badRequest('query_too_short', 'Type at least 2 characters');

    const eid = normalizeEpistoId(q);
    if (eid) {
      // Exact Episto ID lookup works even for unsearchable profiles: the ID is
      // something the person chose to share.
      const row = db.one('SELECT * FROM accounts WHERE episto_id = ?', eid);
      if (!row || isBlockedEither(db, me, row.id)) return { people: [], circles: [] };
      return { people: [{ ...publicAccount(row), relationship: relationship(db, me, row.id), matchedBy: 'episto_id' }], circles: [] };
    }

    const uname = normalizeUsername(q).replace(/[^a-z0-9_.]/g, '');
    const like = `${uname.replace(/[%_]/g, (c) => `\\${c}`)}%`;
    const people = db.all(
      `SELECT a.* FROM accounts a JOIN privacy p ON p.account_id = a.id
        WHERE p.searchable = 1 AND a.id != ?
          AND (a.username LIKE ? ESCAPE '\\' OR a.display_name LIKE ? ESCAPE '\\')
          AND NOT EXISTS (SELECT 1 FROM blocks b WHERE (b.blocker_id = a.id AND b.blocked_id = ?) OR (b.blocker_id = ? AND b.blocked_id = a.id))
        ORDER BY (a.username = ?) DESC, length(a.username) ASC
        LIMIT 20`,
      me, like, `%${q.replace(/[%_\\]/g, (c) => `\\${c}`)}%`, me, me, uname,
    );
    const circles = db.all(
      `SELECT c.id, c.slug, c.name, c.description,
              (SELECT COUNT(*) FROM circle_members m WHERE m.circle_id = c.id AND m.state = 'active') AS members
         FROM circles c WHERE c.visibility = 'public' AND (c.name LIKE ? ESCAPE '\\' OR c.slug LIKE ? ESCAPE '\\')
        ORDER BY members DESC LIMIT 10`,
      `%${q.replace(/[%_\\]/g, (c) => `\\${c}`)}%`, like,
    );
    return {
      people: people.map((a) => ({ ...publicAccount(a), relationship: relationship(db, me, a.id), matchedBy: 'name' })),
      circles,
    };
  }, { rate: { key: 'search', limit: 60, windowMs: 60_000, by: 'account' } });

  router.get('/v1/discover/people', (ctx) => {
    const me = ctx.auth.accountId;
    const filter = ctx.query.get('interest') ? normalizeInterest(ctx.query.get('interest')) : null;
    const myInterests = db.all('SELECT interest FROM interests WHERE account_id = ?', me).map((r) => r.interest);
    const interests = filter ? [filter] : myInterests;
    if (interests.length === 0) return { people: [], hint: 'Add interests to your profile to get suggestions.' };

    const placeholders = interests.map(() => '?').join(',');
    const rows = db.all(
      `SELECT a.*, COUNT(i.interest) AS shared
         FROM interests i
         JOIN accounts a ON a.id = i.account_id
         JOIN privacy p ON p.account_id = a.id
        WHERE i.interest IN (${placeholders})
          AND a.id != ?
          AND p.discoverable = 1
          AND NOT EXISTS (SELECT 1 FROM connections c WHERE c.account_id = ? AND c.other_id = a.id)
          AND NOT EXISTS (SELECT 1 FROM discover_dismissals d WHERE d.account_id = ? AND d.dismissed_id = a.id)
          AND NOT EXISTS (SELECT 1 FROM blocks b WHERE (b.blocker_id = a.id AND b.blocked_id = ?) OR (b.blocker_id = ? AND b.blocked_id = a.id))
        GROUP BY a.id
        ORDER BY shared DESC, a.created_at DESC
        LIMIT 30`,
      ...interests, me, me, me, me, me,
    );
    const people = rows.map((a) => {
      const shared = sharedInterests(db, me, a.id);
      const mutual = db.one(
        'SELECT COUNT(*) AS n FROM connections c1 JOIN connections c2 ON c1.other_id = c2.other_id WHERE c1.account_id = ? AND c2.account_id = ?',
        me, a.id,
      ).n;
      const reasons = [];
      if (shared.length) reasons.push(`You both follow ${shared.slice(0, 3).join(', ')}${shared.length > 3 ? ` and ${shared.length - 3} more` : ''}`);
      if (mutual) reasons.push(`${mutual} mutual connection${mutual === 1 ? '' : 's'}`);
      return {
        ...publicAccount(a),
        bio: a.bio,
        relationship: relationship(db, me, a.id),
        mutualInterests: shared,
        mutualConnections: mutual,
        score: shared.length * 2 + Math.min(mutual, 5),
        reasons,
      };
    });
    people.sort((x, y) => y.score - x.score);
    return { people: people.slice(0, 20) };
  }, { rate: { key: 'discover', limit: 60, windowMs: 60_000, by: 'account' } });

  router.post('/v1/discover/dismiss', (ctx) => {
    const id = str(ctx.body, 'accountId', { max: 64 });
    db.run('INSERT OR IGNORE INTO discover_dismissals (account_id, dismissed_id, created_at) VALUES (?, ?, ?)', ctx.auth.accountId, id, ctx.now);
    return { ok: true };
  });

  router.get('/v1/discover/circles', (ctx) => {
    const me = ctx.auth.accountId;
    const filter = ctx.query.get('interest') ? normalizeInterest(ctx.query.get('interest')) : null;
    const mine = new Set(filter ? [filter] : db.all('SELECT interest FROM interests WHERE account_id = ?', me).map((r) => r.interest));
    const rows = db.all(
      `SELECT c.*, (SELECT COUNT(*) FROM circle_members m WHERE m.circle_id = c.id AND m.state = 'active') AS members
         FROM circles c
        WHERE c.visibility = 'public'
          AND NOT EXISTS (SELECT 1 FROM circle_members m WHERE m.circle_id = c.id AND m.account_id = ?)
        ORDER BY members DESC LIMIT 200`,
      me,
    );
    const circles = rows
      .map((c) => {
        const tags = JSON.parse(c.interests_json);
        const overlap = tags.filter((t) => mine.has(t));
        return {
          id: c.id, slug: c.slug, name: c.name, description: c.description, members: c.members, interests: tags,
          reasons: overlap.length ? [`Matches your interest in ${overlap.slice(0, 2).join(' and ')}`] : [],
          score: overlap.length * 10 + Math.log2(1 + c.members),
        };
      })
      .filter((c) => (mine.size === 0 ? true : c.reasons.length > 0))
      .sort((a, b) => b.score - a.score)
      .slice(0, 20);
    return { circles };
  });
}
