import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'crypto.dart';

/// Secrets live in the iOS Keychain / Android Keystore-backed storage.
/// `first_unlock_this_device` lets background sync read the key after the
/// first unlock, and keeps it off iCloud backups.
class KeyStore {
  KeyStore({this.namespace = 'eidos'});

  final String namespace;

  static const FlutterSecureStorage _s = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  String _k(String name) => '$namespace.$name';

  Future<List<int>> dataKey() async {
    final v = await _s.read(key: _k('datakey'));
    if (v != null && v.isNotEmpty) return base64Decode(v);
    final b = await CryptoBox.newKey();
    await _s.write(key: _k('datakey'), value: base64Encode(b));
    return b;
  }

  Future<void> setDataKey(List<int> key) => _s.write(key: _k('datakey'), value: base64Encode(key));

  Future<String?> read(String name) => _s.read(key: _k(name));

  Future<void> write(String name, String? value) async {
    if (value == null || value.isEmpty) {
      await _s.delete(key: _k(name));
    } else {
      await _s.write(key: _k(name), value: value);
    }
  }
}
