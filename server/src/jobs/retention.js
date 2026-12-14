// Server-side retention. Expiry is enforced here (and in every query), not
// merely hidden by clients.
import { endCall, RING_TIMEOUT_MS } from '../features/calls.js';

const DAY = 86_400_000;
export const MESSAGE_MEDIA_RETENTION_MS = 30 * DAY;

export function runRetention({ db, hub, media, now }) {
  const t = now();
  const stats = {};

  // Disappearing messages: drop ciphertext once expired.
  const expired = db.all('SELECT id, conversation_id, seq FROM messages WHERE expires_at IS NOT NULL AND expires_at <= ? AND deleted_at IS NULL LIMIT 5000', t);
  for (const m of expired) db.run('UPDATE messages SET ciphertext = NULL, deleted_at = ? WHERE id = ?', t, m.id);
  stats.messagesExpired = expired.length;

  // Stories past their duration that the owner did not keep in the archive
  // (and that are not in a highlight) are deleted along with their media.
  const stories = db.all(
    `SELECT s.id, s.media_id FROM stories s
      WHERE (s.expires_at <= ? AND s.keep_in_archive = 0 AND NOT EXISTS (SELECT 1 FROM highlight_items h WHERE h.story_id = s.id))
         OR (s.deleted_at IS NOT NULL AND s.deleted_at <= ?)
      LIMIT 5000`,
    t, t - DAY,
  );
  for (const s of stories) {
    db.run('DELETE FROM stories WHERE id = ?', s.id);
    if (s.media_id && !db.one('SELECT 1 FROM stories WHERE media_id = ?', s.media_id)) {
      db.run('DELETE FROM media WHERE id = ?', s.media_id);
      media.remove(s.media_id);
    }
  }
  stats.storiesPurged = stories.length;

  // Encrypted message attachments are kept for 30 days.
  const oldMedia = db.all("SELECT id FROM media WHERE purpose = 'message' AND created_at <= ? LIMIT 5000", t - MESSAGE_MEDIA_RETENTION_MS);
  for (const m of oldMedia) {
    db.run('DELETE FROM media WHERE id = ?', m.id);
    media.remove(m.id);
  }
  stats.attachmentsPurged = oldMedia.length;

  // View-once attachments that every other active member has opened.
  const seen = db.all(
    `SELECT m.id FROM media m
      WHERE m.once = 1 AND m.purpose = 'message'
        AND NOT EXISTS (
          SELECT 1 FROM conversation_members cm
           WHERE cm.conversation_id = m.conversation_id AND cm.account_id != m.owner_id AND cm.state = 'active'
             AND NOT EXISTS (SELECT 1 FROM media_views v WHERE v.media_id = m.id AND v.account_id = cm.account_id))
      LIMIT 5000`,
  );
  for (const m of seen) {
    db.run('DELETE FROM media WHERE id = ?', m.id);
    media.remove(m.id);
  }
  stats.viewOncePurged = seen.length;

  stats.notesPurged = db.run('DELETE FROM notes WHERE (expires_at IS NOT NULL AND expires_at <= ?) OR (deleted_at IS NOT NULL AND deleted_at <= ?)', t - 7 * DAY, t - 7 * DAY).changes;
  stats.challengesPurged = db.run('DELETE FROM challenges WHERE expires_at <= ?', t - 3_600_000).changes;
  stats.sessionsPurged = db.run('DELETE FROM sessions WHERE (revoked_at IS NOT NULL AND revoked_at <= ?) OR expires_at <= ?', t - 30 * DAY, t - 30 * DAY).changes;
  stats.holdsReleased = db.run('DELETE FROM username_holds WHERE release_at <= ?', t).changes;
  stats.invitesPurged = db.run('DELETE FROM invites WHERE (expires_at IS NOT NULL AND expires_at <= ?) OR (revoked_at IS NOT NULL AND revoked_at <= ?)', t - DAY, t - DAY).changes;
  stats.keyPackagesPurged = db.run('DELETE FROM key_packages WHERE claimed_at IS NOT NULL AND claimed_at <= ?', t - 30 * DAY).changes;

  // Unanswered calls become missed calls.
  const ringing = db.all("SELECT id FROM calls WHERE state = 'ringing' AND created_at <= ?", t - RING_TIMEOUT_MS);
  for (const c of ringing) {
    const invited = db.all("SELECT account_id FROM call_participants WHERE call_id = ? AND state = 'invited'", c.id).map((r) => r.account_id);
    endCall(db, hub, c.id, t, 'missed');
    hub.emit(invited, 'call.missed', { callId: c.id });
  }
  stats.callsMissed = ringing.length;
  return stats;
}
