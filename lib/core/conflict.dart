import 'dart:convert';

/// The parts of a record that sync decisions depend on.
class SyncMeta {
  const SyncMeta({
    required this.version,
    required this.updatedAt,
    required this.deviceId,
    required this.deleted,
    this.dirty = false,
    this.syncedVersion = 0,
    this.fingerprint = '',
  });

  final int version;
  final int updatedAt;
  final String deviceId;
  final bool deleted;
  final bool dirty;
  final int syncedVersion;
  final String fingerprint;
}

enum SyncOutcome {
  /// The record is new to this device.
  insert,

  /// Remote is newer and this device has no unsynced edits.
  takeRemote,

  /// Nothing to do (remote is older, or already known).
  ignore,

  /// Both sides changed but ended up identical.
  converged,

  /// Both sides changed; this device's change wins and is pushed again.
  localWins,

  /// Both sides changed; the remote change wins.
  remoteWins,
}

class SyncDecision {
  const SyncDecision(this.outcome, {this.keepLoserCopy = false, this.nextVersion = 0});

  final SyncOutcome outcome;

  /// When true the losing side is kept as a separate "conflict copy" record so
  /// no writing is ever lost. The loser is always kept in version history too.
  final bool keepLoserCopy;

  /// Version to give the winning local record so the server accepts it.
  final int nextVersion;

  @override
  String toString() => 'SyncDecision($outcome, copy: $keepLoserCopy, next: $nextVersion)';
}

/// Deterministic conflict resolution, identical on Android and iOS.
///
/// Rules:
/// 1. Unchanged locally: the higher version wins.
/// 2. Changed on both sides: an edit beats a deletion (nothing is lost by
///    accident); otherwise the later edit wins, ties broken by device id so
///    every device reaches the same answer. The loser becomes a conflict copy.
SyncDecision decide(SyncMeta? local, SyncMeta remote) {
  if (local == null) return const SyncDecision(SyncOutcome.insert);

  if (!local.dirty) {
    if (remote.version > local.version) return const SyncDecision(SyncOutcome.takeRemote);
    if (remote.version == local.version &&
        remote.fingerprint != local.fingerprint &&
        isLater(remote, local)) {
      return const SyncDecision(SyncOutcome.takeRemote);
    }
    return const SyncDecision(SyncOutcome.ignore);
  }

  // Local has unsynced changes.
  if (remote.version <= local.syncedVersion) return const SyncDecision(SyncOutcome.ignore);

  if (remote.fingerprint == local.fingerprint && remote.deleted == local.deleted) {
    return const SyncDecision(SyncOutcome.converged);
  }

  final next = (local.version > remote.version ? local.version : remote.version) + 1;

  if (local.deleted != remote.deleted) {
    return local.deleted
        ? const SyncDecision(SyncOutcome.remoteWins)
        : SyncDecision(SyncOutcome.localWins, nextVersion: next);
  }

  final bothAlive = !local.deleted && !remote.deleted;
  return isLater(local, remote)
      ? SyncDecision(SyncOutcome.localWins, keepLoserCopy: bothAlive, nextVersion: next)
      : SyncDecision(SyncOutcome.remoteWins, keepLoserCopy: bothAlive);
}

bool isLater(SyncMeta a, SyncMeta b) {
  if (a.updatedAt != b.updatedAt) return a.updatedAt > b.updatedAt;
  return a.deviceId.compareTo(b.deviceId) > 0;
}

/// JSON with map keys sorted, so equal content always serialises identically.
String canonicalJson(Object? v) {
  Object? norm(Object? x) {
    if (x is Map) {
      final keys = x.keys.map((k) => k.toString()).toList()..sort();
      return {for (final k in keys) k: norm(x[k])};
    }
    if (x is List) return x.map(norm).toList();
    return x;
  }

  return jsonEncode(norm(v));
}

/// 64-bit content fingerprint (two independent 32-bit hashes).
String fingerprintOf(Object? v) {
  final bytes = utf8.encode(canonicalJson(v));
  var a = 0x811c9dc5;
  var b = 5381;
  for (final c in bytes) {
    a = ((a ^ c) * 0x01000193) & 0xffffffff;
    b = ((b * 33) ^ c) & 0xffffffff;
  }
  return '${a.toRadixString(16).padLeft(8, '0')}${b.toRadixString(16).padLeft(8, '0')}';
}
