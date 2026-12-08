// Username rules and impersonation protection.
//
// - Allowed: 3–30 chars of a–z, 0–9, "_" and ".", starting with a letter,
//   no leading/trailing/consecutive dots.
// - Uniqueness is enforced on a *skeleton* that folds look-alikes
//   (0/o, 1/l/i, rn/m, vv/w, and the separators "_" and "."), so
//   "harry_", "har.ry" and "harry" collide, as do "lily" and "1ily".
// - Reserved words cannot be registered by anyone.

export const USERNAME_RE = /^[a-z](?:[a-z0-9_]|\.(?!\.))*[a-z0-9_]$/;

const RESERVED = new Set([
  'admin', 'administrator', 'root', 'system', 'support', 'help', 'helpdesk', 'security', 'official',
  'moderator', 'mod', 'staff', 'team', 'api', 'www', 'mail', 'about', 'settings', 'privacy', 'terms',
  'login', 'signin', 'signup', 'register', 'account', 'accounts', 'me', 'you', 'null', 'undefined',
  'everyone', 'here', 'connect', 'circles', 'stories', 'notes', 'discover', 'vault', 'billing',
  'verify', 'verified', 'trust', 'safety', 'abuse', 'report', 'noreply', 'postmaster', 'hostmaster',
]);

export function normalizeUsername(input) {
  if (typeof input !== 'string') return '';
  return input.normalize('NFKC').trim().replace(/^@/, '').toLowerCase();
}

export function usernameSkeleton(normalized) {
  return normalized
    .replace(/[._]/g, '')
    .replace(/0/g, 'o')
    .replace(/[1i]/g, 'l')
    .replace(/rn/g, 'm')
    .replace(/vv/g, 'w');
}

/** Returns null when valid, otherwise a short reason code. */
export function usernameProblem(normalized) {
  if (normalized.length < 3) return 'too_short';
  if (normalized.length > 30) return 'too_long';
  if (!USERNAME_RE.test(normalized)) return 'invalid_characters';
  const skeleton = usernameSkeleton(normalized);
  if (RESERVED.has(normalized) || RESERVED.has(skeleton)) return 'reserved';
  if (skeleton.includes('epl5to') || skeleton.includes('eplsto')) return 'reserved';
  return null;
}
