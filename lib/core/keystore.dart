import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

/// Secrets live in the iOS Keychain / Android Keystore-backed storage.
/// `first_unlock_this_device` lets background sync read the key after the
/// first unlock, and keeps it off iCloud backups.
///
/// On Android the data key also has a second copy in the app's private
/// `no_backup` folder. Android leaves that folder out of cloud backups and
/// device transfers, and no other app can read it. Some phones' Keystore
/// storage has been known to lose entries after the app is killed; with the
/// copy, saved items never become unreadable because of that.
class KeyStore {
  KeyStore({this.namespace = 'eidos', this.backupDir});

  final String namespace;

  /// Where the second copy of the data key lives (Android), or null.
  final Directory? backupDir;

  static const FlutterSecureStorage _s = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  String _k(String name) => '$namespace.$name';

  File? get _copy => backupDir == null ? null : File(p.join(backupDir!.path, '$namespace.key'));

  /// The app's `no_backup` folder, next to the folder path_provider gives as
  /// application support (`<data>/files` on Android).
  static Directory? androidNoBackupDir(Directory support) {
    if (!Platform.isAndroid || p.basename(support.path) != 'files') return null;
    return Directory(p.join(p.dirname(support.path), 'no_backup'));
  }

  Future<List<int>?> readSecureKey() async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final v = await _s.read(key: _k('datakey'));
        return v == null || v.isEmpty ? null : base64Decode(v);
      } catch (e) {
        debugPrint('EIDOS: secure storage read failed ($attempt): $e');
        await Future<void>.delayed(Duration(milliseconds: 200 * (attempt + 1)));
      }
    }
    return null;
  }

  Future<void> writeSecureKey(List<int> key) async {
    try {
      await _s.write(key: _k('datakey'), value: base64Encode(key));
    } catch (e) {
      debugPrint('EIDOS: secure storage write failed: $e');
    }
  }

  Future<List<int>?> readBackupCopy() async {
    final f = _copy;
    if (f == null) return null;
    try {
      if (!await f.exists()) return null;
      final v = (await f.readAsString()).trim();
      return v.isEmpty ? null : base64Decode(v);
    } catch (e) {
      debugPrint('EIDOS: key copy unreadable: $e');
      return null;
    }
  }

  Future<void> writeBackupCopy(List<int> key) async {
    final f = _copy;
    if (f == null) return;
    try {
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(base64Encode(key), flush: true);
      await tmp.rename(f.path);
    } catch (e) {
      debugPrint('EIDOS: key copy not written: $e');
    }
  }

  /// Replaces the data key everywhere it is kept.
  Future<void> setDataKey(List<int> key) async {
    await writeSecureKey(key);
    await writeBackupCopy(key);
  }

  Future<String?> read(String name) => _s.read(key: _k(name));

  Future<void> write(String name, String? value) async {
    if (value == null || value.isEmpty) {
      await _s.delete(key: _k(name));
    } else {
      await _s.write(key: _k(name), value: value);
    }
  }
}
