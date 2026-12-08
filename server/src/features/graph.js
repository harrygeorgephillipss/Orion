// Shared social-graph and audience rules. Every privacy decision on the
// server goes through these functions so the rules live in one place.

export function isBlockedEither(db, a, b) {
  return !!db.one('SELECT 1 FROM blocks WHERE (blocker_id = ? AND blocked_id = ?) OR (blocker_id = ? AND blocked_id = ?)', a, b, b, a);
}

export function areConnected(db, a, b) {
  return !!db.one('SELECT 1 FROM connections WHERE account_id = ? AND other_id = ?', a, b);
}

export function closeFriendsListId(db, ownerId) {
  return db.one("SELECT id FROM audience_lists WHERE owner_id = ? AND kind = 'close_friends'", ownerId)?.id;
}

export function inList(db, listId, memberId) {
  return !!db.one('SELECT 1 FROM audience_list_members WHERE list_id = ? AND member_id = ?', listId, memberId);
}

export function isCircleMember(db, circleId, accountId) {
  return !!db.one("SELECT 1 FROM circle_members WHERE circle_id = ? AND account_id = ? AND state = 'active'", circleId, accountId);
}

export function privacyOf(db, accountId) {
  return db.one('SELECT * FROM privacy WHERE account_id = ?', accountId);
}

/**
 * Can `viewerId` see content `ownerId` published to `audience`?
 * audience: everyone | connections | close_friends | list | selected | circle
 */
export function audienceAllows(db, { viewerId, ownerId, audience, listId = null, storyId = null, circleId = null }) {
  if (viewerId === ownerId) return true;
  if (isBlockedEither(db, viewerId, ownerId)) return false;
  switch (audience) {
    case 'everyone': {
      const p = privacyOf(db, ownerId);
      return p?.profile_visibility === 'public' || areConnected(db, viewerId, ownerId);
    }
    case 'connections':
      return areConnected(db, viewerId, ownerId);
    case 'close_friends': {
      const id = closeFriendsListId(db, ownerId);
      return !!id && inList(db, id, viewerId);
    }
    case 'list': {
      if (!listId) return false;
      const owned = db.one('SELECT 1 FROM audience_lists WHERE id = ? AND owner_id = ?', listId, ownerId);
      return !!owned && inList(db, listId, viewerId);
    }
    case 'selected':
      return !!storyId && !!db.one('SELECT 1 FROM story_selected WHERE story_id = ? AND account_id = ?', storyId, viewerId);
    case 'circle':
      return !!circleId && isCircleMember(db, circleId, viewerId);
    default:
      return false;
  }
}

/** 'full' | 'limited' | null (null = must not be shown at all) */
export function profileAccess(db, viewerId, ownerId) {
  if (viewerId === ownerId) return 'full';
  if (isBlockedEither(db, viewerId, ownerId)) return null;
  const p = privacyOf(db, ownerId);
  if (!p) return null;
  if (p.profile_visibility === 'public' || areConnected(db, viewerId, ownerId)) return 'full';
  return 'limited';
}

export function publicAccount(row) {
  if (!row) return null;
  return {
    id: row.id,
    epistoId: row.episto_id,
    username: row.username,
    displayName: row.display_name,
    avatarMediaId: row.avatar_media_id ?? null,
  };
}

export function accountsById(db, ids) {
  const out = new Map();
  for (const id of new Set(ids)) {
    const row = db.one('SELECT id, episto_id, username, display_name, avatar_media_id FROM accounts WHERE id = ?', id);
    if (row) out.set(id, publicAccount(row));
  }
  return out;
}

export function sharedInterests(db, a, b) {
  return db
    .all('SELECT i1.interest FROM interests i1 JOIN interests i2 ON i1.interest = i2.interest WHERE i1.account_id = ? AND i2.account_id = ? ORDER BY i1.interest', a, b)
    .map((r) => r.interest);
}
