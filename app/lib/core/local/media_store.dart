import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models.dart';

/// Files for attachments and photo Stories, kept in the app's private
/// storage (`<app documents>/media/<folder>/`). They stay when EPISTO closes,
/// are not visible to other apps, and are removed with the app.
class MediaStore {
  MediaStore(this.root);

  /// The app's documents folder.
  final Directory root;

  static const folders = {'photo': 'photos', 'video': 'videos', 'voice': 'voice', 'file': 'files', 'story': 'stories', 'sticker': 'stickers'};

  /// Side of a sticker image, in pixels.
  static const stickerSide = 512;

  /// Longest side of a photo sent in standard quality.
  static const standardSide = 1600;

  static Future<MediaStore> open() async {
    final store = MediaStore(await getApplicationDocumentsDirectory());
    await store._loadRemote();
    return store;
  }

  String get _mediaDir => p.join(root.path, 'media');

  /// A file under EPISTO's media folder, or a draft in the temporary folder
  /// (what the camera and pickers return). Any other path — a message
  /// could carry one — resolves to a file that does not exist.
  File fileOf(String path) {
    final full = p.normalize(p.isAbsolute(path) ? path : p.join(root.path, path));
    if (p.isWithin(_mediaDir, full)) return File(full);
    if (p.isAbsolute(path)) {
      for (final drafts in [Directory.systemTemp.path, p.join(root.parent.path, 'cache')]) {
        if (p.isWithin(p.normalize(drafts), full)) return File(full);
      }
    }
    return File(p.join(_mediaDir, '.unavailable'));
  }

  File fileFor(Attachment a) {
    if (a.isRemote) {
      final id = safeId(a.media!);
      return fileOf(_remote[id] ?? remotePath(a));
    }
    return fileOf(a.file);
  }

  // ── Files that came through a server ────────────────────────────────────
  // Received attachments are downloaded to media/<folder>/r_<media id>.<ext>.
  // Your own uploads stay where they were saved; remote.json maps their media
  // id to that file, and lists view-once media already opened here.
  final Map<String, String> _remote = {};
  final Set<String> _opened = {};

  /// Media ids are server-made; anything else is stripped.
  static String safeId(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');

  String remotePath(Attachment a) {
    final folder = folders[a.kind] ?? 'files';
    final ext = extensionOf(a.name).replaceAll(RegExp(r'[^a-z0-9]'), '');
    return p.join('media', folder, 'r_${safeId(a.media ?? '')}${ext.isEmpty ? '' : '.$ext'}');
  }

  File get _remoteIndex => File(p.join(_mediaDir, 'remote.json'));

  Future<void> _loadRemote() async {
    try {
      final f = _remoteIndex;
      if (!await f.exists()) return;
      final j = jMap(jsonDecode(await f.readAsString()));
      jMap(j['files']).forEach((k, v) => _remote[k] = jStr(v));
      _opened.addAll(jStrList(j['opened']));
    } catch (_) {
      // A damaged index only means re-downloading.
    }
  }

  Future<void> _saveRemote() async {
    await Directory(_mediaDir).create(recursive: true);
    await _remoteIndex.writeAsString(jsonEncode({'files': _remote, 'opened': _opened.toList()}), flush: true);
  }

  /// Your own upload [a] is now on the server as [mediaId].
  Future<void> linkUpload(String mediaId, Attachment a) async {
    if (a.file.isEmpty) return;
    _remote[safeId(mediaId)] = a.file;
    await _saveRemote();
  }

  /// Where a downloaded copy of [a] goes; its folder exists afterwards.
  Future<File> downloadTarget(Attachment a) async {
    final f = fileOf(remotePath(a));
    await f.parent.create(recursive: true);
    return f;
  }

  bool wasOpened(String mediaId) => _opened.contains(safeId(mediaId));

  /// A view-once photo or video was opened: its copy here is deleted and it
  /// is never downloaded again.
  Future<void> markOpened(Attachment a) async {
    if (!a.isRemote) return;
    final id = safeId(a.media!);
    _opened.add(id);
    final own = _remote.remove(id);
    if (own != null) await delete(own);
    await delete(remotePath(a));
    await _saveRemote();
  }

  // ── Your stickers, with a server (on this phone only) ──────────────────
  File get _shelfFile => File(p.join(_mediaDir, 'stickers', 'shelf.json'));

  Future<List<Sticker>> shelf() async {
    try {
      final f = _shelfFile;
      if (!await f.exists()) return const [];
      return jList(jsonDecode(await f.readAsString())).map(Sticker.fromJson).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveShelf(List<Sticker> list) async {
    await _shelfFile.parent.create(recursive: true);
    await _shelfFile.writeAsString(jsonEncode([for (final s in list) s.toJson()]), flush: true);
  }

  Future<Sticker> addToShelf(Uint8List png) async {
    final rel = await saveSticker(png);
    final sticker = Sticker(id: newId(), file: rel, createdAt: DateTime.now());
    await _saveShelf([sticker, ...await shelf()]);
    return sticker;
  }

  Future<void> removeFromShelf(String id) async {
    final list = await shelf();
    final gone = list.where((s) => s.id == id).toList();
    await _saveShelf(list.where((s) => s.id != id).toList());
    for (final s in gone) {
      await delete(s.file);
    }
  }

  Future<bool> exists(Attachment a) => fileFor(a).exists();

  /// A new relative path for [kind], making sure its folder exists.
  Future<String> _newPath(String kind, String id, String ext) async {
    final folder = folders[kind] ?? 'files';
    await Directory(p.join(root.path, 'media', folder)).create(recursive: true);
    return p.join('media', folder, '$id${ext.isEmpty ? '' : '.$ext'}');
  }

  static String newId() {
    final r = math.Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(16, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static String extensionOf(String path) {
    final e = p.extension(path).replaceFirst('.', '').toLowerCase();
    return e.length > 8 ? '' : e;
  }

  static String mimeFor(String ext, String kind) {
    switch (ext) {
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'heic':
      case 'heif':
        return 'image/heic';
      case 'mp4':
      case 'm4v':
        return 'video/mp4';
      case 'mov':
        return 'video/quicktime';
      case 'webm':
        return 'video/webm';
      case '3gp':
        return 'video/3gpp';
      case 'm4a':
      case 'aac':
        return 'audio/mp4';
      case 'mp3':
        return 'audio/mpeg';
      case 'pdf':
        return 'application/pdf';
      case 'txt':
        return 'text/plain';
      case 'doc':
        return 'application/msword';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'xls':
        return 'application/vnd.ms-excel';
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'ppt':
        return 'application/vnd.ms-powerpoint';
      case 'pptx':
        return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      case 'zip':
        return 'application/zip';
    }
    return switch (kind) { 'photo' => 'image/jpeg', 'video' => 'video/mp4', 'voice' => 'audio/mp4', _ => 'application/octet-stream' };
  }

  /// Copies [from] to [to] in chunks, reporting progress from 0 to 1.
  Future<int> _copy(File from, File to, void Function(double)? onProgress) async {
    final total = await from.length();
    final sink = to.openWrite();
    var done = 0;
    try {
      await for (final chunk in from.openRead()) {
        sink.add(chunk);
        done += chunk.length;
        onProgress?.call(total == 0 ? 1 : done / total);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    return total;
  }

  /// Saves a photo. Standard quality is re-encoded as a JPEG of at most
  /// [standardSide] pixels (which also drops location and camera details);
  /// full quality keeps the original file.
  Future<Attachment> savePhoto(String source, {required bool full, required bool viewOnce, void Function(double)? onProgress}) async {
    final id = newId();
    final src = File(source);
    final ext = extensionOf(source);
    if (!full) {
      onProgress?.call(0.1);
      final bytes = await src.readAsBytes();
      onProgress?.call(0.25);
      final jpeg = await compressPhoto(bytes);
      if (jpeg != null) {
        onProgress?.call(0.85);
        final rel = await _newPath('photo', id, 'jpg');
        await fileOf(rel).writeAsBytes(jpeg.bytes, flush: true);
        onProgress?.call(1);
        return Attachment(
          id: id,
          kind: 'photo',
          file: rel,
          name: 'photo.jpg',
          mime: 'image/jpeg',
          size: jpeg.bytes.length,
          width: jpeg.width,
          height: jpeg.height,
          viewOnce: viewOnce,
        );
      }
      // The phone could not decode it here (an unusual format): keep the
      // original rather than fail.
    }
    final rel = await _newPath('photo', id, ext.isEmpty ? 'jpg' : ext);
    final size = await _copy(src, fileOf(rel), onProgress);
    final dims = await imageSize(fileOf(rel));
    return Attachment(
      id: id,
      kind: 'photo',
      file: rel,
      name: 'photo.${ext.isEmpty ? 'jpg' : ext}',
      mime: mimeFor(ext, 'photo'),
      size: size,
      width: dims?.width,
      height: dims?.height,
      viewOnce: viewOnce,
      full: true,
    );
  }

  Future<Attachment> saveVideo(String source,
      {required bool viewOnce, int? width, int? height, int? durationMs, void Function(double)? onProgress}) async {
    final id = newId();
    final ext = extensionOf(source);
    final rel = await _newPath('video', id, ext.isEmpty ? 'mp4' : ext);
    final size = await _copy(File(source), fileOf(rel), onProgress);
    return Attachment(
      id: id,
      kind: 'video',
      file: rel,
      name: 'video.${ext.isEmpty ? 'mp4' : ext}',
      mime: mimeFor(ext, 'video'),
      size: size,
      width: width,
      height: height,
      durationMs: durationMs,
      viewOnce: viewOnce,
    );
  }

  /// Moves a finished recording into storage.
  Future<Attachment> saveVoice(String source, {required int durationMs, required List<double> waveform}) async {
    final id = newId();
    final ext = extensionOf(source);
    final rel = await _newPath('voice', id, ext.isEmpty ? 'm4a' : ext);
    final from = File(source);
    final to = fileOf(rel);
    try {
      await from.rename(to.path);
    } on FileSystemException {
      await _copy(from, to, null);
      await from.delete().catchError((_) => from);
    }
    return Attachment(
      id: id,
      kind: 'voice',
      file: rel,
      name: 'voice.${ext.isEmpty ? 'm4a' : ext}',
      mime: mimeFor(ext, 'voice'),
      size: await to.length(),
      durationMs: durationMs,
      waveform: waveform,
    );
  }

  Future<Attachment> saveFile(String source, {required String name, void Function(double)? onProgress}) async {
    final id = newId();
    final ext = extensionOf(name);
    final rel = await _newPath('file', id, ext);
    final size = await _copy(File(source), fileOf(rel), onProgress);
    return Attachment(id: id, kind: 'file', file: rel, name: name, mime: mimeFor(ext, 'file'), size: size);
  }

  /// Saves the image of a photo Story; returns its relative path.
  Future<String> saveStoryImage(Uint8List bytes, String mime) async {
    final ext = mime.contains('png') ? 'png' : 'jpg';
    final rel = await _newPath('story', newId(), ext);
    await fileOf(rel).writeAsBytes(bytes, flush: true);
    return rel;
  }

  /// Saves a sticker you made (a PNG); returns its relative path.
  Future<String> saveSticker(Uint8List png) async {
    final rel = await _newPath('sticker', newId(), 'png');
    await fileOf(rel).writeAsBytes(png, flush: true);
    return rel;
  }

  /// A sticker from your collection, as an attachment of its own: a copy,
  /// so deleting the message or the sticker never takes the other with it.
  Future<Attachment> stickerAttachment(String file) async {
    final id = newId();
    final rel = await _newPath('sticker', id, 'png');
    final size = await _copy(fileOf(file), fileOf(rel), null);
    return Attachment(
      id: id,
      kind: 'sticker',
      file: rel,
      name: 'sticker.png',
      mime: 'image/png',
      size: size,
      width: stickerSide,
      height: stickerSide,
    );
  }

  Future<void> delete(String path) async {
    if (path.isEmpty) return;
    final f = fileOf(path);
    // Only files inside EPISTO's own media folder are ever deleted.
    if (!p.isWithin(p.join(root.path, 'media'), f.path)) return;
    try {
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      // Already gone.
    }
  }

  /// Bytes used per folder: photos, videos, voice, files, stories.
  Future<Map<String, int>> usage() async {
    final out = <String, int>{};
    for (final folder in folders.values) {
      var total = 0;
      final dir = Directory(p.join(root.path, 'media', folder));
      if (await dir.exists()) {
        await for (final e in dir.list(followLinks: false)) {
          if (e is File) {
            try {
              total += await e.length();
            } on FileSystemException {
              // Ignore files removed while counting.
            }
          }
        }
      }
      out[folder] = total;
    }
    return out;
  }

  /// Deletes every media file.
  Future<void> eraseAll() async {
    final dir = Directory(p.join(root.path, 'media'));
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// Width and height of an image file, or null when it cannot be read.
  static Future<({int width, int height})?> imageSize(File f) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromFilePath(f.path);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final size = (width: descriptor.width, height: descriptor.height);
      descriptor.dispose();
      buffer.dispose();
      return size;
    } catch (_) {
      return null;
    }
  }

  /// Decodes [bytes] at no more than [standardSide] pixels on the longest
  /// side (the phone's own decoder, which also handles HEIC and EXIF
  /// rotation), then encodes a JPEG in a background isolate.
  static Future<({Uint8List bytes, int width, int height})?> compressPhoto(Uint8List bytes, {int maxSide = standardSide, int quality = 82}) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final codec = await ui.instantiateImageCodecWithSize(buffer, getTargetSize: (w, h) {
        final longest = math.max(w, h);
        if (longest <= maxSide) return const ui.TargetImageSize();
        // Only the width is given; the decoder keeps the aspect ratio.
        return ui.TargetImageSize(width: math.max(1, (w * maxSide / longest).round()));
      });
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final w = image.width;
      final h = image.height;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      codec.dispose();
      if (data == null) return null;
      final rgba = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final jpeg = await Isolate.run(() => _encodeJpeg(rgba, w, h, quality));
      return (bytes: jpeg, width: w, height: h);
    } catch (_) {
      return null;
    }
  }
}

/// RGBA (premultiplied) to JPEG, with transparent areas on white.
Uint8List _encodeJpeg(Uint8List rgba, int w, int h, int quality) {
  final rgb = Uint8List(w * h * 3);
  for (var i = 0, j = 0; i + 3 < rgba.length && j + 2 < rgb.length; i += 4, j += 3) {
    final under = 255 - rgba[i + 3];
    rgb[j] = math.min(255, rgba[i] + under);
    rgb[j + 1] = math.min(255, rgba[i + 1] + under);
    rgb[j + 2] = math.min(255, rgba[i + 2] + under);
  }
  final image = img.Image.fromBytes(width: w, height: h, bytes: rgb.buffer, numChannels: 3);
  return img.encodeJpg(image, quality: quality);
}
