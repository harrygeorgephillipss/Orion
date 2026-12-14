import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'local/media_store.dart';
import 'session_store.dart';

/// The chat wallpaper, shown behind Chats and conversations: one of
/// EPISTO's own, or a photo from this phone. Kept on this phone only (the
/// photo as a smaller copy in EPISTO's own storage), never sent anywhere.
class WallpaperSettings extends ChangeNotifier {
  /// EPISTO's own wallpapers, each with a dark and a light version.
  static const presets = ['graphite', 'dusk', 'tide', 'moss', 'dots', 'lines'];

  static String nameOf(String id) => switch (id) {
        'graphite' => 'Graphite',
        'dusk' => 'Dusk',
        'tide' => 'Tide',
        'moss' => 'Moss',
        'dots' => 'Dots',
        'lines' => 'Lines',
        'photo' => 'Your photo',
        _ => 'None',
      };

  SessionStore? _store;
  String _id = 'none';
  double _dim = 0;
  bool _soft = false;
  String? _photo;

  /// 'none', one of [presets], or 'photo'.
  String get id => _id;

  /// How much the wallpaper is faded towards the background, 0 to 0.8.
  double get dim => _dim;

  /// Soft focus (a blur), for photos.
  bool get soft => _soft;

  /// The path of the photo's copy, while there is one.
  String? get photo => _photo;

  bool get on => _id != 'none' && (_id != 'photo' || _photo != null);
  String get name => nameOf(on ? _id : 'none');

  Future<void> load(SessionStore store) async {
    _store = store;
    try {
      final raw = await store.wallpaper();
      if (raw == null || raw.isEmpty) return;
      final j = jsonDecode(raw);
      if (j is! Map) return;
      final photo = j['photo'];
      _photo = photo is String && photo.isNotEmpty && File(photo).existsSync() ? photo : null;
      final id = j['id'];
      _id = id is String && (presets.contains(id) || (id == 'photo' && _photo != null)) ? id : 'none';
      final dim = j['dim'];
      _dim = dim is num ? dim.toDouble().clamp(0.0, 0.8) : 0.0;
      _soft = j['soft'] == true;
    } catch (_) {
      // A wallpaper is a nicety: start without one.
    }
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      await _store?.setWallpaper(jsonEncode({'id': _id, 'dim': _dim, 'soft': _soft, 'photo': _photo}));
    } catch (_) {}
  }

  /// One of [presets], 'none', or 'photo' (the photo chosen before).
  Future<void> choose(String id) async {
    if (id == 'photo' && _photo == null) return;
    if (id != 'photo' && id != 'none' && !presets.contains(id)) return;
    _id = id;
    _dim = id == 'photo' ? 0.35 : 0;
    _soft = false;
    notifyListeners();
    await _save();
  }

  /// While a slider moves, [save] is false: only where it stops is kept.
  Future<void> setDim(double value, {bool save = true}) async {
    _dim = value.clamp(0.0, 0.8);
    notifyListeners();
    if (save) await _save();
  }

  Future<void> setSoft(bool value) async {
    _soft = value;
    notifyListeners();
    await _save();
  }

  /// Keeps a copy of a photo from the phone (at most 1400 pixels on its
  /// longest side) and uses it. False if it could not be read.
  Future<bool> usePhoto(Uint8List bytes) async {
    final small = await MediaStore.compressPhoto(bytes, maxSide: 1400, quality: 82);
    if (small == null) return false;
    final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/wallpaper');
    await dir.create(recursive: true);
    final file = File('${dir.path}/wall-${DateTime.now().millisecondsSinceEpoch}.jpg');
    await file.writeAsBytes(small.bytes, flush: true);
    // Only the newest copy is kept.
    for (final f in dir.listSync()) {
      if (f.path == file.path) continue;
      try {
        f.deleteSync();
      } catch (_) {}
    }
    _photo = file.path;
    _id = 'photo';
    _dim = 0.35;
    _soft = false;
    notifyListeners();
    await _save();
    return true;
  }
}
