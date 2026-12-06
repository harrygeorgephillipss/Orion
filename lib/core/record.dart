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
  static const doc = 'doc';
  static const link = 'link';
  static const project = 'project';
  static const habit = 'habit';
  static const playlist = 'playlist';
  static const activity = 'activity';
  static const settings = 'settings';
  static const wellbeing = 'wellbeing';

  /// Types a person browses and searches. Aspirations became projects in 0.2.
  static const all = <String>[
    note, doc, link, vault, journal, voice, visual, task, habit, project, creation, track, playlist, chat,
  ];

  /// Never searched, never organized, never sent to Claude by default.
  static const restricted = <String>{identity, vault, wellbeing, activity, settings};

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
        return 'Conversation';
      case doc:
        return 'File';
      case link:
        return 'Link';
      case project:
        return 'Project';
      case habit:
        return 'Habit';
      case playlist:
        return 'Playlist';
      case activity:
        return 'Activity';
      case settings:
        return 'Settings';
      case wellbeing:
        return 'Wellbeing';
    }
    return type;
  }
}

/// Fixed id so every device edits the same identity record.
const kIdentityId = 'identity-0000-4000-8000-000000000001';

/// Fixed ids for the other singletons, shared by every device.
const kSettingsId = 'settings-0000-4000-8000-000000000001';
const kWellbeingId = 'wellbeing-0000-4000-8000-000000000001';

/// Keys that hold ids or machine data, skipped by search.
const _skipKeys = <String>{
  'org', 'links', 'tracks', 'attachments', 'related', 'source', 'project', 'days', 'reflections', 'conflictOf',
  'conflictDevice', 'ext', 'media',
};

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
  bool get favorite => data['favorite'] == true;
  String get collection => (data['collection'] ?? '').toString().trim();
  String? get project => data['project'] is String && (data['project'] as String).isNotEmpty ? data['project'] as String : null;

  List<String> get links {
    final l = data['links'];
    if (l is List) return l.map((e) => e.toString()).toList();
    return <String>[];
  }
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
    final u = (data['url'] ?? '').toString().trim();
    if (u.isNotEmpty) return u;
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
        for (final e in v.entries) {
          if (!_skipKeys.contains(e.key)) walk(e.value);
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
