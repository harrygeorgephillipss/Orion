import 'dart:convert';

import 'crypto.dart';

/// The text sealed under the data key and kept in the database, so a key can
/// be checked before it is used.
const kKeyCheckText = 'eidos-key-check-v1';

/// The phone has saved items but neither copy of their key fits them.
/// EIDOS never makes a new key in this state: that would hide every saved
/// item for good. The app asks what to do instead.
class KeyUnavailable implements Exception {
  KeyUnavailable(this.items, {this.background = false});
  final int items;
  final bool background;

  @override
  String toString() => background
      ? 'The background task found no key; it changed nothing.'
      : 'EIDOS could not find the key for the $items items saved on this phone.';
}

enum KeySource { secure, backupCopy, created, startedFresh }

class ResolvedKey {
  ResolvedKey(this.key, this.source);
  final List<int> key;
  final KeySource source;
}

Future<String> sealKeyCheck(List<int> key) async => base64Encode(await CryptoBox(key).encrypt(utf8.encode(kKeyCheckText)));

/// True when [key] opens what this database holds: the key check if there is
/// one, otherwise any of the newest records.
Future<bool> keyFits(List<int> key, {String? keyCheck, List<List<int>> samples = const []}) async {
  final box = CryptoBox(key);
  if (keyCheck != null) {
    try {
      return utf8.decode(await box.decrypt(base64Decode(keyCheck))) == kKeyCheckText;
    } catch (_) {
      return false;
    }
  }
  if (samples.isEmpty) return true;
  for (final s in samples) {
    try {
      await box.decrypt(s);
      return true;
    } catch (_) {}
  }
  return false;
}

/// Finds the data key without ever losing data.
///
/// * The key lives in the phone's secure storage, with a second copy in the
///   app's private no-backup folder on Android (some phones' secure storage
///   can lose entries).
/// * A key is used only if it opens what is already saved.
/// * A missing copy is repaired from the other one.
/// * A new key is made only when nothing is saved yet, and only by the app,
///   never by a background task.
Future<ResolvedKey> resolveDataKey({
  required Future<List<int>?> Function() readSecure,
  required Future<List<int>?> Function() readBackupCopy,
  required Future<void> Function(List<int>) writeSecure,
  required Future<void> Function(List<int>) writeBackupCopy,
  required Future<String?> Function() readKeyCheck,
  required Future<void> Function(String) writeKeyCheck,
  required Future<List<List<int>>> Function() samples,
  required Future<int> Function() itemCount,
  bool background = false,
  bool startFresh = false,
  Future<List<int>> Function()? newKey,
}) async {
  final secure = await readSecure();
  final copy = await readBackupCopy();
  final check = await readKeyCheck();
  final sampled = check == null ? await samples() : const <List<int>>[];
  final empty = check == null && sampled.isEmpty;

  List<int>? key;
  var source = KeySource.secure;
  if (secure != null && await keyFits(secure, keyCheck: check, samples: sampled)) {
    key = secure;
  } else if (copy != null && await keyFits(copy, keyCheck: check, samples: sampled)) {
    key = copy;
    source = KeySource.backupCopy;
  }

  if (key == null) {
    if (background) throw KeyUnavailable(empty ? 0 : await itemCount(), background: true);
    if (!empty && !startFresh) throw KeyUnavailable(await itemCount());
    key = await (newKey ?? CryptoBox.newKey)();
    source = empty ? KeySource.created : KeySource.startedFresh;
  }

  if (!background) {
    if (secure == null || !sameBytes(secure, key)) await writeSecure(key);
    if (copy == null || !sameBytes(copy, key)) await writeBackupCopy(key);
    if (check == null || source == KeySource.startedFresh) await writeKeyCheck(await sealKeyCheck(key));
  }
  return ResolvedKey(key, source);
}
