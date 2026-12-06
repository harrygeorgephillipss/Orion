import 'dart:convert';

/// Every piece of EIDOS data is a [Rec] of one of these types. One generic,
/// versioned record shape keeps storage, sync, history and search identical
/// across modules and across Android and iOS.
class RecType {
  static const note = 'note';
  static const vault = 'vault';
  static const journal = 'journal';
  static const voice = 'voice';
  static const visual = 'visual';
  static const task = 'task';
  static const aspiration = 'aspiration';
  static const creation = 'creation';
  static const track = 'track';
  static const identity = 'identity';
  static const chat = 'chat';

  static const all = <String>[
    note, vault, journal, voice, visual, task, aspiration, creation, track, identity, chat,
  ];

  static String label(String type) {
    switch (type) {
      case note:
        return 'Note';
      case vault:
        return 'Vault';
      case journal:
        return 'Journal';
      case voice:
        return 'Voice';
      case visual:
        return 'Visual diary';
      case task:
        return 'Task';
      case aspiration:
        return 'Aspiration';
      case creation:
        return 'Creative';
      case track:
        return 'SOUND';
      case identity:
        return 'Identity';
      case chat:
        return 'Claude';
    }
    return type;
  }
}

/// Fixed id so every device edits the same identity record.
const kIdentityId = 'identity-0000-4000-8000-000000000001';

class Rec {
  Rec({
    required this.id,
    required this.type,
    required this.data,
    required this.createdAt,
    required this.updatedAt,
    required this.version,
    required this.deviceId,
    this.deleted = false,
    this.dirty = true,
    this.syncedVersion = 0,
    this.media,
    this.remoteMedia,
  });

  /// UUID v4 (or a fixed id for singletons). Identical on every device.
  final String id;
  final String type;
  Map<String, dynamic> data;

  /// Milliseconds since epoch, UTC.
  final int createdAt;
  int updatedAt;

  /// Increments on every change. The server only accepts higher versions.
  int version;

  /// The device that made the last change.
  String deviceId;
  bool deleted;

  /// True while this device holds a change the server has not accepted yet.
  bool dirty;

  /// The last version this device knows the server holds.
  int syncedVersion;

  /// Local file name inside the media folder (never an absolute path, because
  /// iOS moves the app container between installs and updates).
  String? media;

  /// Object path in cloud storage, shared by every device.
  String? remoteMedia;

  String get title => (data['title'] ?? '').toString();
  String get body => (data['body'] ?? '').toString();

  List<String> get tags {
    final t = data['tags'];
    if (t is List) return t.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    return <String>[];
  }

  bool get isConflictCopy => data['conflictOf'] != null;
  DateTime get updated => DateTime.fromMillisecondsSinceEpoch(updatedAt);
  DateTime get created => DateTime.fromMillisecondsSinceEpoch(createdAt);

  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    for (final line in body.split('\n')) {
      final l = line.trim();
      if (l.isNotEmpty) return l.length > 60 ? '${l.substring(0, 58)}…' : l;
    }
    final c = (data['caption'] ?? '').toString().trim();
    if (c.isNotEmpty) return c;
    return 'Untitled';
  }

  /// Every string inside the record, for the search engine.
  String get searchText {
    final b = StringBuffer();
    void walk(Object? v) {
      if (v is String) {
        b
          ..write(v)
          ..write(' ');
      } else if (v is Map) {
        for (final x in v.values) {
          walk(x);
        }
      } else if (v is List) {
        for (final x in v) {
          walk(x);
        }
      }
    }

    walk(data);
    return b.toString();
  }

  Rec clone() => Rec(
        id: id,
        type: type,
        data: deepCopy(data),
        createdAt: createdAt,
        updatedAt: updatedAt,
        version: version,
        deviceId: deviceId,
        deleted: deleted,
        dirty: dirty,
        syncedVersion: syncedVersion,
        media: media,
        remoteMedia: remoteMedia,
      );

  static Map<String, dynamic> deepCopy(Map<String, dynamic> m) =>
      (jsonDecode(jsonEncode(m)) as Map).cast<String, dynamic>();
}
