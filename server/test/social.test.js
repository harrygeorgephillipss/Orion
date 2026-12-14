import { test, describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { startServer, register, connectPair, openSocket, call, PNG } from './helpers/harness.js';

async function uploadPng(u, purpose = 'story', query = '') {
  const res = await call(u.srv.base, 'POST', `/v1/media?purpose=${purpose}${query}`, {
    token: u.token, raw: PNG, headers: { 'content-type': 'image/png' },
  });
  assert.equal(res.status, 201, JSON.stringify(res.body));
  return res.body.media.id;
}

describe('Stories: server-side audiences and expiry', () => {
  let srv, owner, friend, close, stranger, follower;
  before(async () => {
    srv = await startServer();
    owner = await register(srv, 'storyteller');
    friend = await register(srv, 'friend');
    close = await register(srv, 'closefriend');
    stranger = await register(srv, 'stranger');
    follower = await register(srv, 'follower');
    await connectPair(owner, friend);
    await connectPair(owner, close);
    const lists = await owner.get('/v1/lists');
    const cf = lists.body.lists.find((l) => l.kind === 'close_friends');
    await owner.put(`/v1/lists/${cf.id}/members`, { accountIds: [close.id, stranger.id] });
  });
  after(async () => { await srv.close(); });

  const sees = async (u, storyId) => (await u.get(`/v1/stories/${storyId}`)).status === 200;

  test('photo story with media: only the audience can open the story or download the media', async () => {
    const mediaId = await uploadPng(owner);
    const s = (await owner.post('/v1/stories', { kind: 'photo', mediaId, caption: 'Morning light', audience: 'connections' })).body.story;
    assert.equal(s.audience, 'connections');
    assert.equal(await sees(friend, s.id), true);
    assert.equal(await sees(stranger, s.id), false);
    assert.equal((await friend.get(`/v1/media/${mediaId}`)).status, 200);
    const denied = await stranger.get(`/v1/media/${mediaId}`);
    assert.equal(denied.status, 404, 'media is protected by the same audience rule');
  });

  test('Close Friends only includes connections, and viewers see the Close Friends label', async () => {
    const s = (await owner.post('/v1/stories', { kind: 'text', text: 'Just for you', audience: 'close_friends', style: { background: 'copper' } })).body.story;
    assert.equal(await sees(close, s.id), true);
    assert.equal(await sees(friend, s.id), false);
    assert.equal(await sees(stranger, s.id), false, 'non-connections were filtered out of the list');
    assert.equal((await close.get(`/v1/stories/${s.id}`)).body.story.audience, 'close_friends');
  });

  test('selected individuals', async () => {
    const s = (await owner.post('/v1/stories', { kind: 'text', text: 'Selected', audience: 'selected', selectedIds: [friend.id] })).body.story;
    assert.equal(await sees(friend, s.id), true);
    assert.equal(await sees(close, s.id), false);
  });

  test('"everyone" respects a connections-only profile, and follows of public profiles', async () => {
    const pub = (await owner.post('/v1/stories', { kind: 'text', text: 'Public', audience: 'everyone' })).body.story;
    assert.equal(await sees(stranger, pub.id), true);
    assert.equal((await follower.post(`/v1/follows/${owner.id}`)).status, 200);
    const feed = await follower.get('/v1/stories/feed');
    assert.ok(feed.body.groups.some((g) => g.owner.id === owner.id && g.stories.some((s) => s.id === pub.id)));
    assert.ok(feed.body.groups.every((g) => g.stories.every((s) => s.audience !== 'close_friends')));
    await owner.patch('/v1/me/privacy', { profileVisibility: 'connections' });
    assert.equal(await sees(stranger, pub.id), false);
    await owner.patch('/v1/me/privacy', { profileVisibility: 'public' });
  });

  test('blocked people never see stories', async () => {
    const s = (await owner.post('/v1/stories', { kind: 'text', text: 'Hi', audience: 'everyone' })).body.story;
    await owner.post(`/v1/blocks/${stranger.id}`);
    assert.equal(await sees(stranger, s.id), false);
    await owner.del(`/v1/blocks/${stranger.id}`);
  });

  test('views, reactions, polls and a viewer list visible only to the owner', async () => {
    const sock = await openSocket(srv, owner.token);
    const s = (await owner.post('/v1/stories', {
      kind: 'text', text: 'Which cover?', audience: 'connections', poll: { question: 'Pick one', options: ['Ivory', 'Copper'] },
    })).body.story;
    await friend.post(`/v1/stories/${s.id}/view`);
    await friend.post(`/v1/stories/${s.id}/react`, { emoji: '✨' });
    await sock.waitFor('story.reaction', (x) => x.storyId === s.id);
    const voted = await friend.post(`/v1/stories/${s.id}/poll`, { option: 1 });
    assert.deepEqual(voted.body.story.poll.counts, [0, 1]);
    assert.equal((await friend.post(`/v1/stories/${s.id}/poll`, { option: 0 })).body.error.code, 'already_voted');
    const viewers = await owner.get(`/v1/stories/${s.id}/viewers`);
    assert.equal(viewers.body.viewers[0].account.id, friend.id);
    assert.equal(viewers.body.viewers[0].reaction, '✨');
    assert.equal((await friend.get(`/v1/stories/${s.id}/viewers`)).status, 404);
    const target = await friend.post(`/v1/stories/${s.id}/reply-target`);
    assert.equal(target.body.accountId, owner.id);
    sock.close();
  });

  test('expiry is enforced by the server; the owner keeps an archive; highlights keep the audience', async () => {
    const s6 = (await owner.post('/v1/stories', { kind: 'text', text: 'Six hours', audience: 'connections', durationHours: 6 })).body.story;
    const gone = (await owner.post('/v1/stories', { kind: 'text', text: 'No archive', audience: 'connections', keepInArchive: false })).body.story;
    assert.equal((await owner.post('/v1/stories', { kind: 'text', text: 'bad', durationHours: 3 })).status, 400);
    const hl = await owner.post('/v1/highlights', { title: 'Best', storyIds: [s6.id] });
    srv.advance(7 * 3_600_000);
    const feed = await friend.get('/v1/stories/feed');
    assert.ok(!feed.body.groups.some((g) => g.stories.some((s) => s.id === s6.id)), 'expired stories leave the feed');
    assert.equal((await friend.post(`/v1/stories/${s6.id}/react`, { emoji: '👍' })).status, 404);
    const highlight = await friend.get(`/v1/highlights/${hl.body.highlight.id}`);
    assert.equal(highlight.body.stories.length, 1, 'connections can see it in the highlight');
    assert.equal((await stranger.get(`/v1/highlights/${hl.body.highlight.id}`)).body.stories.length, 0, 'audience still applies');

    srv.advance(24 * 3_600_000);
    const stats = await srv.retention();
    assert.ok(stats.storiesPurged >= 1);
    assert.equal((await owner.get(`/v1/stories/${gone.id}`)).status, 404, 'non-archived stories are deleted');
    const archive = await owner.get('/v1/stories/archive');
    assert.ok(archive.body.stories.some((s) => s.id === s6.id && s.expired));
  });

  test('muting hides someone\'s stories without telling them', async () => {
    await owner.post('/v1/stories', { kind: 'text', text: 'Muted?', audience: 'connections' });
    await friend.post(`/v1/mutes/${owner.id}`, { stories: true, notes: false });
    const feed = await friend.get('/v1/stories/feed');
    assert.ok(!feed.body.groups.some((g) => g.owner.id === owner.id));
    await friend.del(`/v1/mutes/${owner.id}`);
  });

  test('uploads are checked against their declared type', async () => {
    const res = await call(srv.base, 'POST', '/v1/media?purpose=story', {
      token: owner.token, raw: Buffer.from('<html>not an image</html>'), headers: { 'content-type': 'image/png' },
    });
    assert.equal(res.body.error.code, 'content_mismatch');
    const svg = await call(srv.base, 'POST', '/v1/media?purpose=avatar', {
      token: owner.token, raw: Buffer.from('<svg/>'), headers: { 'content-type': 'image/svg+xml' },
    });
    assert.equal(svg.status, 415);
  });
});

describe('Notes', () => {
  let srv, a, b, c;
  before(async () => {
    srv = await startServer();
    a = await register(srv, 'noter');
    b = await register(srv, 'reader');
    c = await register(srv, 'outside');
    await connectPair(a, b);
  });
  after(async () => { await srv.close(); });

  test('one live note per person, visible to the chosen audience, expiring after 24 hours', async () => {
    await a.post('/v1/notes', { text: 'first', audience: 'connections' });
    const n = (await a.post('/v1/notes', { text: 'Reading Rilke tonight', emoji: '📖', prompt: 'reading', audience: 'connections' })).body.note;
    const tray = await b.get('/v1/notes/tray');
    assert.equal(tray.body.notes.length, 1);
    assert.equal(tray.body.notes[0].note.text, 'Reading Rilke tonight');
    assert.equal((await c.get('/v1/notes/tray')).body.notes.length, 0);
    assert.equal((await a.post('/v1/notes', { text: 'x'.repeat(121) })).status, 400);
    const reply = await b.post(`/v1/notes/${n.id}/reply-target`);
    assert.equal(reply.body.accountId, a.id);
    assert.equal((await c.post(`/v1/notes/${n.id}/reply-target`)).status, 404);
    srv.advance(25 * 3_600_000);
    assert.equal((await b.get('/v1/notes/tray')).body.notes.length, 0);
  });

  test('a pinned note shows on the profile and does not expire', async () => {
    const n = (await a.post('/v1/notes', { text: 'Pinned thought', pinned: true, audience: 'everyone' })).body.note;
    assert.equal(n.expiresAt, null);
    const profile = await c.get(`/v1/accounts/${a.id}`);
    assert.equal(profile.body.profile.pinnedNote.text, 'Pinned thought');
    await a.patch(`/v1/notes/${n.id}`, { text: 'Edited thought' });
    assert.equal((await c.get(`/v1/accounts/${a.id}`)).body.profile.pinnedNote.text, 'Edited thought');
    await a.del(`/v1/notes/${n.id}`);
    assert.equal((await c.get(`/v1/accounts/${a.id}`)).body.profile.pinnedNote, null);
  });
});

describe('Discover', () => {
  let srv, me, music, hidden, blocked, design;
  before(async () => {
    srv = await startServer();
    me = await register(srv, 'seeker');
    music = await register(srv, 'melody');
    design = await register(srv, 'typeface');
    hidden = await register(srv, 'hidden');
    blocked = await register(srv, 'blockedone');
    await me.put('/v1/me/interests', { interests: ['Music', 'design', 'Film'] });
    await music.put('/v1/me/interests', { interests: ['Music', 'Film'] });
    await design.put('/v1/me/interests', { interests: ['Design'] });
    await hidden.put('/v1/me/interests', { interests: ['Music', 'Film', 'Design'] });
    await hidden.patch('/v1/me/privacy', { discoverable: false, searchable: false });
    await blocked.put('/v1/me/interests', { interests: ['Music'] });
    await blocked.post(`/v1/blocks/${me.id}`);
  });
  after(async () => { await srv.close(); });

  test('suggests people by shared interests and explains why', async () => {
    const res = await me.get('/v1/discover/people');
    const ids = res.body.people.map((p) => p.id);
    assert.deepEqual(ids, [music.id, design.id]);
    assert.deepEqual(res.body.people[0].mutualInterests, ['Film', 'Music']);
    assert.match(res.body.people[0].reasons[0], /Film, Music/);
    const filtered = await me.get('/v1/discover/people?interest=design');
    assert.deepEqual(filtered.body.people.map((p) => p.id), [design.id]);
  });

  test('dismissed suggestions stay hidden', async () => {
    await me.post('/v1/discover/dismiss', { accountId: design.id });
    assert.ok(!(await me.get('/v1/discover/people')).body.people.some((p) => p.id === design.id));
  });

  test('search by username honours search visibility; Episto ID lookup is exact', async () => {
    assert.deepEqual((await me.get('/v1/discover/search?q=mel')).body.people.map((p) => p.username), ['melody']);
    assert.equal((await me.get('/v1/discover/search?q=hidd')).body.people.length, 0);
    const byId = await me.get(`/v1/discover/search?q=${hidden.account.epistoId.toLowerCase()}`);
    assert.equal(byId.body.people[0].id, hidden.id);
    assert.equal((await me.get('/v1/discover/search?q=blockedone')).body.people.length, 0);
    assert.equal((await me.get('/v1/discover/search?q=m')).status, 400);
  });

  test('connection requests respect the recipient\'s policy', async () => {
    await music.patch('/v1/me/privacy', { connectionRequests: 'mutual_interests' });
    const noShared = await register(srv, 'noshared');
    assert.equal((await noShared.post('/v1/connections/requests', { accountId: music.id })).body.error.code, 'requests_restricted');
    assert.equal((await me.post('/v1/connections/requests', { accountId: music.id })).body.status, 'request_sent');
    const incoming = await music.get('/v1/connections/requests');
    assert.deepEqual(incoming.body.incoming[0].mutualInterests, ['Film', 'Music']);
    assert.equal((await music.post('/v1/connections/requests', { accountId: me.id })).body.status, 'connected', 'a mutual request connects');
    assert.equal((await me.get(`/v1/accounts/${music.id}`)).body.profile.relationship, 'connected');
  });

  test('invitation links expose only public identifiers', async () => {
    const inv = await me.get('/v1/me/invite');
    assert.deepEqual(Object.keys(inv.body).sort(), ['deepLink', 'displayName', 'epistoId', 'url', 'username']);
  });
});

describe('Circles: role-based permissions on the server', () => {
  let srv, owner, admin, mod, member, outsider, circle, announcements, general;
  before(async () => {
    srv = await startServer();
    owner = await register(srv, 'cowner');
    admin = await register(srv, 'cadmin');
    mod = await register(srv, 'cmod');
    member = await register(srv, 'cmember');
    outsider = await register(srv, 'coutsider');
    circle = (await owner.post('/v1/circles', { name: 'Night Readers', description: 'Slow books', interests: ['Literature'] })).body.circle;
    announcements = circle.channels.find((c) => c.kind === 'announcements');
    general = circle.channels.find((c) => c.name === 'general');
    for (const u of [admin, mod, member]) assert.equal((await u.post(`/v1/circles/${circle.id}/join`)).body.state, 'active');
    await owner.patch(`/v1/circles/${circle.id}/members/${admin.id}`, { role: 'admin' });
    await admin.patch(`/v1/circles/${circle.id}/members/${mod.id}`, { role: 'moderator' });
  });
  after(async () => { await srv.close(); });

  test('only moderators and above post announcements; members discuss and reply', async () => {
    assert.equal((await member.post(`/v1/circles/${circle.id}/channels/${announcements.id}/posts`, { body: 'Hi all' })).body.error.code, 'announcement_only');
    const ann = await mod.post(`/v1/circles/${circle.id}/channels/${announcements.id}/posts`, { body: 'Meeting Friday' });
    assert.equal(ann.status, 201);
    assert.equal((await member.post(`/v1/circles/${circle.id}/channels/${announcements.id}/posts`, { body: 'See you', parentId: ann.body.post.id })).status, 201, 'members can reply in a thread');
    const post = await member.post(`/v1/circles/${circle.id}/channels/${general.id}/posts`, { body: 'Currently reading Woolf' });
    assert.equal(post.status, 201);
    const reacted = await owner.post(`/v1/circle-posts/${post.body.post.id}/reactions`, { emoji: '📚' });
    assert.deepEqual(reacted.body.post.reactions, [{ emoji: '📚', count: 1, mine: true }]);
    assert.equal((await outsider.post(`/v1/circles/${circle.id}/channels/${general.id}/posts`, { body: 'hey' })).body.error.code, 'not_member');
  });

  test('nobody can act above their role, whatever the request says', async () => {
    assert.equal((await admin.patch(`/v1/circles/${circle.id}/members/${member.id}`, { role: 'admin' })).status, 403, 'admins cannot mint admins');
    assert.equal((await mod.patch(`/v1/circles/${circle.id}/members/${member.id}`, { role: 'moderator' })).status, 403, 'moderators cannot change roles');
    assert.equal((await mod.del(`/v1/circles/${circle.id}/members/${admin.id}`)).status, 403, 'moderators cannot remove admins');
    assert.equal((await member.post(`/v1/circles/${circle.id}/channels`, { name: 'secret' })).status, 403);
    assert.equal((await admin.patch(`/v1/circles/${circle.id}/members/${owner.id}`, { role: 'member' })).status, 403);
    assert.equal((await member.del(`/v1/circles/${circle.id}`)).status, 403);
  });

  test('moderation: delete posts, ban, and banned people cannot rejoin', async () => {
    const p = (await member.post(`/v1/circles/${circle.id}/channels/${general.id}/posts`, { body: 'spam spam' })).body.post;
    assert.equal((await mod.del(`/v1/circle-posts/${p.id}`)).status, 200);
    assert.equal((await mod.post(`/v1/circles/${circle.id}/bans/${member.id}`)).status, 200);
    assert.equal((await member.post(`/v1/circles/${circle.id}/join`)).body.error.code, 'banned');
    await mod.del(`/v1/circles/${circle.id}/bans/${member.id}`);
    assert.equal((await member.post(`/v1/circles/${circle.id}/join`)).body.state, 'active');
  });

  test('private Circles are invisible to outsiders and need approval or an invite', async () => {
    const priv = (await owner.post('/v1/circles', { name: 'Inner Room', visibility: 'private' })).body.circle;
    assert.equal((await outsider.get(`/v1/circles/${priv.id}`)).status, 404);
    assert.equal((await outsider.post(`/v1/circles/${priv.id}/join`)).body.state, 'pending');
    assert.equal((await outsider.get(`/v1/circles/${priv.id}`)).status, 404);
    assert.equal((await owner.post(`/v1/circles/${priv.id}/members/${outsider.id}/approve`)).status, 200);
    assert.equal((await outsider.get(`/v1/circles/${priv.id}`)).status, 200);
    const inv = (await owner.post(`/v1/circles/${priv.id}/invites`, {})).body;
    assert.equal((await member.post(`/v1/invites/${inv.token}/accept`)).body.type, 'circle');
    assert.equal((await member.get(`/v1/circles/${priv.id}`)).body.circle.me.role, 'member');
  });

  test('events, polls and Circle Stories', async () => {
    assert.equal((await member.post(`/v1/circles/${circle.id}/events`, { title: 'Reading night', startsAt: srv.clock.t + 86_400_000 })).status, 403);
    assert.equal((await mod.post(`/v1/circles/${circle.id}/events`, { title: 'Reading night', startsAt: srv.clock.t + 86_400_000 })).status, 201);
    assert.equal((await outsider.get(`/v1/circles/${circle.id}/events`)).body.events.length, 1, 'public Circle events are visible');
    const poll = (await member.post(`/v1/circles/${circle.id}/polls`, { question: 'Next book?', options: ['Woolf', 'Rilke'] })).body.poll;
    const voted = await owner.post(`/v1/circle-polls/${poll.id}/vote`, { option: 0 });
    assert.deepEqual(voted.body.poll.counts, [1, 0]);
    const story = (await member.post('/v1/stories', { kind: 'text', text: 'Circle only', audience: 'circle', circleId: circle.id })).body.story;
    assert.equal((await owner.get(`/v1/stories/${story.id}`)).status, 200);
    assert.equal((await outsider.get(`/v1/stories/${story.id}`)).status, 404);
  });

  test('Discover suggests public Circles by interest', async () => {
    await outsider.put('/v1/me/interests', { interests: ['Literature'] });
    await outsider.post(`/v1/circles/${circle.id}/leave`).catch(() => {});
    const fresh = await register(srv, 'freshreader');
    await fresh.put('/v1/me/interests', { interests: ['Literature'] });
    const res = await fresh.get('/v1/discover/circles');
    assert.equal(res.body.circles[0].id, circle.id);
    assert.match(res.body.circles[0].reasons[0], /Literature/);
  });
});
