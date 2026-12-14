// Schema migrations, applied in order. Node tracks them with PRAGMA
// user_version; the Cloudflare Durable Object, which can't, with a _meta row.
// All timestamps are milliseconds since the Unix epoch.

export const MIGRATIONS = [
  `
  -- ── Identity ───────────────────────────────────────────────────────────
  CREATE TABLE accounts (
    id TEXT PRIMARY KEY,
    episto_id TEXT NOT NULL UNIQUE,
    username TEXT NOT NULL UNIQUE,
    username_skeleton TEXT NOT NULL UNIQUE,
    display_name TEXT NOT NULL,
    bio TEXT NOT NULL DEFAULT '',
    links_json TEXT NOT NULL DEFAULT '[]',
    avatar_media_id TEXT,
    cover_media_id TEXT,
    webauthn_user_handle TEXT NOT NULL UNIQUE,
    created_at INTEGER NOT NULL,
    username_changed_at INTEGER
  );

  -- Old usernames are held for the previous owner so nobody can grab them to impersonate.
  CREATE TABLE username_holds (
    skeleton TEXT PRIMARY KEY,
    username TEXT NOT NULL,
    account_id TEXT,
    release_at INTEGER NOT NULL
  );

  CREATE TABLE privacy (
    account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
    profile_visibility TEXT NOT NULL DEFAULT 'public',      -- public | connections
    searchable INTEGER NOT NULL DEFAULT 1,
    discoverable INTEGER NOT NULL DEFAULT 1,
    dm_policy TEXT NOT NULL DEFAULT 'requests',             -- everyone | requests | connections
    connection_requests TEXT NOT NULL DEFAULT 'everyone',  -- everyone | mutual_interests | nobody
    show_online INTEGER NOT NULL DEFAULT 1,
    read_receipts INTEGER NOT NULL DEFAULT 1
  );

  CREATE TABLE interests (
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    interest TEXT NOT NULL,
    PRIMARY KEY (account_id, interest)
  );
  CREATE INDEX interests_by_interest ON interests(interest);

  -- ── Authentication ────────────────────────────────────────────────────
  CREATE TABLE credentials (
    id TEXT PRIMARY KEY,                -- base64url credential id
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    public_key_jwk TEXT NOT NULL,
    alg INTEGER NOT NULL,
    sign_count INTEGER NOT NULL DEFAULT 0,
    transports TEXT NOT NULL DEFAULT '[]',
    aaguid TEXT,
    backup_eligible INTEGER NOT NULL DEFAULT 0,
    backup_state INTEGER NOT NULL DEFAULT 0,
    name TEXT NOT NULL DEFAULT 'Passkey',
    created_at INTEGER NOT NULL,
    last_used_at INTEGER
  );
  CREATE INDEX credentials_by_account ON credentials(account_id);

  CREATE TABLE challenges (
    challenge TEXT PRIMARY KEY,
    kind TEXT NOT NULL,                 -- register | login | add_passkey | recovery_passkey
    account_id TEXT,
    payload TEXT NOT NULL DEFAULT '{}',
    expires_at INTEGER NOT NULL,
    used_at INTEGER
  );

  CREATE TABLE devices (
    id TEXT PRIMARY KEY,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    platform TEXT NOT NULL,
    identity_key TEXT,                  -- MLS signature public key (base64), set by the client
    identity_key_set_at INTEGER,
    created_at INTEGER NOT NULL,
    last_seen_at INTEGER NOT NULL,
    revoked_at INTEGER
  );
  CREATE INDEX devices_by_account ON devices(account_id);

  CREATE TABLE sessions (
    id TEXT PRIMARY KEY,
    token_hash TEXT NOT NULL UNIQUE,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    scope TEXT NOT NULL DEFAULT 'full', -- full | recovery
    created_at INTEGER NOT NULL,
    last_seen_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL,
    revoked_at INTEGER
  );
  CREATE INDEX sessions_by_account ON sessions(account_id);

  CREATE TABLE recovery_codes (
    id INTEGER PRIMARY KEY,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    code_hash TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    used_at INTEGER
  );
  CREATE INDEX recovery_by_account ON recovery_codes(account_id);

  CREATE TABLE security_events (
    id INTEGER PRIMARY KEY,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    kind TEXT NOT NULL,
    detail TEXT NOT NULL DEFAULT '{}',
    created_at INTEGER NOT NULL
  );

  -- ── E2EE key directory (MLS KeyPackages; opaque to the server) ─────────
  CREATE TABLE key_packages (
    id INTEGER PRIMARY KEY,
    device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    ref TEXT NOT NULL,
    data TEXT NOT NULL,
    last_resort INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL,
    claimed_at INTEGER,
    UNIQUE (device_id, ref)
  );

  CREATE TABLE device_inbox (
    id INTEGER PRIMARY KEY,
    device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    kind TEXT NOT NULL,                 -- welcome
    conversation_id TEXT,
    sender_id TEXT,
    payload TEXT NOT NULL,
    created_at INTEGER NOT NULL
  );

  -- ── Social graph ──────────────────────────────────────────────────────
  CREATE TABLE connection_requests (
    from_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    to_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (from_id, to_id)
  );
  CREATE TABLE connections (
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    other_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (account_id, other_id)
  );
  CREATE TABLE follows (
    follower_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    followee_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (follower_id, followee_id)
  );
  CREATE TABLE blocks (
    blocker_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    blocked_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (blocker_id, blocked_id)
  );
  CREATE TABLE mutes (
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    muted_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    stories INTEGER NOT NULL DEFAULT 1,
    notes INTEGER NOT NULL DEFAULT 1,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (account_id, muted_id)
  );
  CREATE TABLE discover_dismissals (
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    dismissed_id TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (account_id, dismissed_id)
  );
  CREATE TABLE audience_lists (
    id TEXT PRIMARY KEY,
    owner_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    kind TEXT NOT NULL,                 -- close_friends | custom
    name TEXT NOT NULL,
    created_at INTEGER NOT NULL
  );
  CREATE TABLE audience_list_members (
    list_id TEXT NOT NULL REFERENCES audience_lists(id) ON DELETE CASCADE,
    member_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    PRIMARY KEY (list_id, member_id)
  );

  -- ── Conversations & messages ──────────────────────────────────────────
  CREATE TABLE conversations (
    id TEXT PRIMARY KEY,
    type TEXT NOT NULL,                 -- direct | group
    direct_key TEXT UNIQUE,
    title TEXT,
    description TEXT NOT NULL DEFAULT '',
    avatar_media_id TEXT,
    created_by TEXT,
    created_at INTEGER NOT NULL,
    who_can_send TEXT NOT NULL DEFAULT 'all',     -- all | admins (announcement mode)
    who_can_edit TEXT NOT NULL DEFAULT 'admins',  -- all | admins
    who_can_add TEXT NOT NULL DEFAULT 'admins',   -- all | admins
    disappear_seconds INTEGER,
    last_seq INTEGER NOT NULL DEFAULT 0,
    last_message_at INTEGER,
    mls_epoch INTEGER NOT NULL DEFAULT 0
  );

  CREATE TABLE conversation_members (
    conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    role TEXT NOT NULL DEFAULT 'member',          -- owner | admin | member
    state TEXT NOT NULL DEFAULT 'active',         -- active | request | left | removed | declined
    joined_at INTEGER NOT NULL,
    joined_seq INTEGER NOT NULL DEFAULT 0,
    delivered_seq INTEGER NOT NULL DEFAULT 0,
    read_seq INTEGER NOT NULL DEFAULT 0,
    muted_until INTEGER,
    archived INTEGER NOT NULL DEFAULT 0,
    requests_sent INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (conversation_id, account_id)
  );
  CREATE INDEX members_by_account ON conversation_members(account_id);

  CREATE TABLE messages (
    id TEXT PRIMARY KEY,
    conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    seq INTEGER NOT NULL,
    sender_id TEXT,
    sender_device_id TEXT,
    client_msg_id TEXT NOT NULL,
    kind TEXT NOT NULL,                 -- application | commit | proposal
    scheme TEXT NOT NULL,               -- mls | dev-plain-v0
    epoch INTEGER,
    ciphertext TEXT,                    -- opaque; NULL once deleted or expired
    created_at INTEGER NOT NULL,
    expires_at INTEGER,
    deleted_at INTEGER,
    UNIQUE (conversation_id, seq),
    UNIQUE (sender_id, client_msg_id)
  );
  CREATE INDEX messages_expiry ON messages(expires_at) WHERE expires_at IS NOT NULL AND deleted_at IS NULL;

  CREATE TABLE pins (
    conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
    pinned_by TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (conversation_id, message_id)
  );

  CREATE TABLE invites (
    token_hash TEXT PRIMARY KEY,
    target_type TEXT NOT NULL,          -- conversation | circle
    target_id TEXT NOT NULL,
    created_by TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    expires_at INTEGER,
    max_uses INTEGER,
    uses INTEGER NOT NULL DEFAULT 0,
    revoked_at INTEGER
  );

  -- ── Media ─────────────────────────────────────────────────────────────
  CREATE TABLE media (
    id TEXT PRIMARY KEY,
    owner_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    purpose TEXT NOT NULL,              -- message | story | avatar | circle
    conversation_id TEXT,
    circle_id TEXT,
    mime TEXT NOT NULL,
    size INTEGER NOT NULL,
    sha256 TEXT NOT NULL,
    created_at INTEGER NOT NULL
  );

  -- ── Stories ───────────────────────────────────────────────────────────
  CREATE TABLE stories (
    id TEXT PRIMARY KEY,
    owner_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    kind TEXT NOT NULL,                 -- photo | video | text
    media_id TEXT,
    text TEXT,
    style_json TEXT NOT NULL DEFAULT '{}',
    caption TEXT,
    extras_json TEXT NOT NULL DEFAULT '{}',
    audience TEXT NOT NULL,             -- everyone | connections | close_friends | list | selected | circle
    audience_list_id TEXT,
    circle_id TEXT,
    allow_replies INTEGER NOT NULL DEFAULT 1,
    allow_reshare INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL,
    keep_in_archive INTEGER NOT NULL DEFAULT 1,
    deleted_at INTEGER
  );
  CREATE INDEX stories_by_owner ON stories(owner_id, created_at);
  CREATE INDEX stories_by_expiry ON stories(expires_at);
  CREATE TABLE story_selected (
    story_id TEXT NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
    account_id TEXT NOT NULL,
    PRIMARY KEY (story_id, account_id)
  );
  CREATE TABLE story_views (
    story_id TEXT NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
    viewer_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    viewed_at INTEGER NOT NULL,
    reaction TEXT,
    PRIMARY KEY (story_id, viewer_id)
  );
  CREATE TABLE story_poll_votes (
    story_id TEXT NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
    voter_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    option_index INTEGER NOT NULL,
    PRIMARY KEY (story_id, voter_id)
  );
  CREATE TABLE highlights (
    id TEXT PRIMARY KEY,
    owner_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    created_at INTEGER NOT NULL
  );
  CREATE TABLE highlight_items (
    highlight_id TEXT NOT NULL REFERENCES highlights(id) ON DELETE CASCADE,
    story_id TEXT NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
    position INTEGER NOT NULL,
    PRIMARY KEY (highlight_id, story_id)
  );

  -- ── Notes ─────────────────────────────────────────────────────────────
  CREATE TABLE notes (
    id TEXT PRIMARY KEY,
    owner_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    text TEXT NOT NULL,
    emoji TEXT,
    link TEXT,
    prompt TEXT,
    audience TEXT NOT NULL,             -- everyone | connections | close_friends | list
    audience_list_id TEXT,
    pinned INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL,
    edited_at INTEGER,
    expires_at INTEGER,
    deleted_at INTEGER
  );
  CREATE INDEX notes_by_owner ON notes(owner_id, created_at);

  -- ── Circles ───────────────────────────────────────────────────────────
  CREATE TABLE circles (
    id TEXT PRIMARY KEY,
    slug TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    visibility TEXT NOT NULL,           -- public | private
    owner_id TEXT NOT NULL,
    avatar_media_id TEXT,
    interests_json TEXT NOT NULL DEFAULT '[]',
    created_at INTEGER NOT NULL
  );
  CREATE TABLE circle_members (
    circle_id TEXT NOT NULL REFERENCES circles(id) ON DELETE CASCADE,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    role TEXT NOT NULL DEFAULT 'member', -- owner | admin | moderator | member
    state TEXT NOT NULL DEFAULT 'active', -- active | pending | banned
    joined_at INTEGER NOT NULL,
    PRIMARY KEY (circle_id, account_id)
  );
  CREATE INDEX circle_members_by_account ON circle_members(account_id);
  CREATE TABLE circle_channels (
    id TEXT PRIMARY KEY,
    circle_id TEXT NOT NULL REFERENCES circles(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    kind TEXT NOT NULL DEFAULT 'discussion', -- discussion | announcements
    position INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL
  );
  CREATE TABLE circle_posts (
    id TEXT PRIMARY KEY,
    circle_id TEXT NOT NULL REFERENCES circles(id) ON DELETE CASCADE,
    channel_id TEXT NOT NULL REFERENCES circle_channels(id) ON DELETE CASCADE,
    author_id TEXT,
    parent_id TEXT,
    body TEXT NOT NULL,
    media_id TEXT,
    pinned INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL,
    edited_at INTEGER,
    deleted_at INTEGER,
    deleted_by TEXT
  );
  CREATE INDEX circle_posts_by_channel ON circle_posts(channel_id, created_at);
  CREATE TABLE circle_reactions (
    post_id TEXT NOT NULL REFERENCES circle_posts(id) ON DELETE CASCADE,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    emoji TEXT NOT NULL,
    PRIMARY KEY (post_id, account_id, emoji)
  );
  CREATE TABLE circle_events (
    id TEXT PRIMARY KEY,
    circle_id TEXT NOT NULL REFERENCES circles(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    starts_at INTEGER NOT NULL,
    ends_at INTEGER,
    created_by TEXT NOT NULL,
    created_at INTEGER NOT NULL
  );
  CREATE TABLE circle_polls (
    id TEXT PRIMARY KEY,
    circle_id TEXT NOT NULL REFERENCES circles(id) ON DELETE CASCADE,
    question TEXT NOT NULL,
    options_json TEXT NOT NULL,
    closes_at INTEGER,
    created_by TEXT NOT NULL,
    created_at INTEGER NOT NULL
  );
  CREATE TABLE circle_poll_votes (
    poll_id TEXT NOT NULL REFERENCES circle_polls(id) ON DELETE CASCADE,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    option_index INTEGER NOT NULL,
    PRIMARY KEY (poll_id, account_id)
  );

  -- ── Calls ─────────────────────────────────────────────────────────────
  CREATE TABLE calls (
    id TEXT PRIMARY KEY,
    conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    initiator_id TEXT NOT NULL,
    kind TEXT NOT NULL,                 -- voice | video
    room TEXT NOT NULL UNIQUE,
    state TEXT NOT NULL,                -- ringing | active | ended
    created_at INTEGER NOT NULL,
    started_at INTEGER,
    ended_at INTEGER
  );
  CREATE TABLE call_participants (
    call_id TEXT NOT NULL REFERENCES calls(id) ON DELETE CASCADE,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    state TEXT NOT NULL,                -- invited | joined | declined | missed | left
    joined_at INTEGER,
    left_at INTEGER,
    PRIMARY KEY (call_id, account_id)
  );

  -- ── Safety ────────────────────────────────────────────────────────────
  CREATE TABLE reports (
    id TEXT PRIMARY KEY,
    reporter_id TEXT NOT NULL,
    target_type TEXT NOT NULL,
    target_id TEXT NOT NULL,
    reason TEXT NOT NULL,
    details TEXT NOT NULL DEFAULT '',
    created_at INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'open'
  );
  `,
  // 2: device keys (see auth/device-keys.js). Only the SHA-256 is stored.
  `
  ALTER TABLE devices ADD COLUMN key_hash TEXT;
  CREATE UNIQUE INDEX devices_by_key ON devices(key_hash) WHERE key_hash IS NOT NULL;
  `,
  // 3: view-once attachments. Each other member can download one once; the
  // file is deleted when all of them have (jobs/retention.js).
  `
  ALTER TABLE media ADD COLUMN once INTEGER NOT NULL DEFAULT 0;
  CREATE TABLE media_views (
    media_id TEXT NOT NULL REFERENCES media(id) ON DELETE CASCADE,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    viewed_at INTEGER NOT NULL,
    PRIMARY KEY (media_id, account_id)
  );
  `,
];
