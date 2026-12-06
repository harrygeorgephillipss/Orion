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
    theme.value = themeMode;
  }

  String get(String k, [String fallback = '']) => _m[k] ?? fallback;

  /// [notify] is false for bookkeeping (queues, recents) that no screen
  /// needs to redraw for.
  Future<void> set(String k, String v, {bool notify = true}) async {
    _m[k] = v;
    await _db.setMeta(k, v);
    if (k == 'theme') theme.value = themeMode;
    if (notify) notifyListeners();
  }

  /// The app's theme alone, so the whole app redraws only when it changes.
  late final ValueNotifier<ThemeMode> theme = ValueNotifier<ThemeMode>(themeMode);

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
