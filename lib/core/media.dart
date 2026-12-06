import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// Media files live in the app's private support folder. Records store only
/// the file name, so paths survive iOS container moves.
class Media {
  static Directory? _dir;
  static Directory get dir => _dir!;

  static Future<void> init({String folder = 'media'}) async {
    final base = await getApplicationSupportDirectory();
    final d = Directory(p.join(base.path, folder));
    if (!await d.exists()) await d.create(recursive: true);
    _dir = d;
  }

  static File file(String name) => File(p.join(dir.path, name));

  static String newName(String ext) => '${const Uuid().v4()}.${ext.isEmpty ? 'bin' : ext}';

  static String extOf(String path) {
    final e = p.extension(path).replaceFirst('.', '').toLowerCase();
    return e.isEmpty ? 'bin' : e;
  }

  /// Copies (or moves) a picked or recorded file into the media folder.
  static Future<String> adopt(String sourcePath, {bool move = false}) async {
    final name = newName(extOf(sourcePath));
    final src = File(sourcePath);
    if (move) {
      try {
        await src.rename(file(name).path);
        return name;
      } catch (_) {
        // Different volume: fall back to copying.
      }
    }
    await src.copy(file(name).path);
    return name;
  }

  static Future<bool> exists(String? name) async => name != null && await file(name).exists();

  static Future<void> remove(String? name) async {
    if (name == null) return;
    final f = file(name);
    if (await f.exists()) await f.delete();
  }

  static bool isVideo(String? name) =>
      name != null && const ['mp4', 'mov', 'm4v', '3gp', 'webm', 'mkv'].contains(extOf(name));
}
