import 'package:flutter/material.dart';

import 'db.dart';

/// Small settings kept in the local database's meta table.
class Prefs extends ChangeNotifier {
  Prefs(this._db);
  final Db _db;
  final Map<String, String> _m = {};

  Future<void> load() async {
    _m
      ..clear()
      ..addAll(await _db.allMeta());
  }

  String get(String k, [String fallback = '']) => _m[k] ?? fallback;

  Future<void> set(String k, String v) async {
    _m[k] = v;
    await _db.setMeta(k, v);
    notifyListeners();
  }

  ThemeMode get themeMode {
    switch (get('theme', 'system')) {
      case 'dark':
        return ThemeMode.dark;
      case 'light':
        return ThemeMode.light;
    }
    return ThemeMode.system;
  }

  bool get lockEnabled => get('lock', '0') == '1';
}
