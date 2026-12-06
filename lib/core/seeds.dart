import 'record.dart';
import 'store.dart';

/// Starting data from Harry's brief. Fixed ids, so every device (and every
/// re-run) creates each item at most once, and a deleted seed stays deleted.
/// Seeds are written with [Store.seed]: a real edit from any device replaces
/// them during sync without producing conflict copies.
const kProjectOrion = 'project-orion';
const kProjectFirex = 'project-firex';
const kProjectAuralis = 'project-auralis';

final seedProjects = <String, Map<String, dynamic>>{
  kProjectOrion: {
    'title': 'ORION',
    'status': 'active',
    'description':
        'Smart-home safety and automation. Detects household hazards and triggers safety responses. Aura is the AI assistant inside ORION.',
    'goals': ['Detect gas, smoke, flame and temperature hazards', 'Respond automatically with ventilation, alarm and alerts', 'Reach a tested, safe prototype'],
    'milestones': [
      {'text': 'Complete prototype', 'done': false},
      {'text': 'Backend and real-time communication', 'done': false},
      {'text': 'Hardware integration', 'done': false},
      {'text': 'Independent Aura AI', 'done': false},
      {'text': 'Android application', 'done': false},
      {'text': 'Testing and safety validation', 'done': false},
    ],
    'inventory': [
      'Arduino UNO',
      'MQ-2 gas/smoke sensor',
      'Flame sensor',
      'DHT22 temperature/humidity sensor',
      '12V exhaust fan',
      '5V ultrasonic mist maker',
      'Single-channel 5V relay',
      'Active emergency buzzer',
      'MG995 servo',
      'SG90 servo',
      'LEDs',
      'SIM800C GSM module',
      '16x2 I2C LCD',
    ],
    'notes':
        'ORION is the project and the app. Aura is the AI assistant inside ORION. ESP32 is reserved for later. The water sensor is out of scope, as are IR and ultrasonic sensors.',
    'resources': <Map<String, dynamic>>[],
    'related': <String>[],
    'tags': ['electronics', 'arduino', 'safety'],
  },
  kProjectFirex: {
    'title': 'FIREX',
    'status': 'archived',
    'description': 'An earlier fire and hazard detection prototype. Kept separate from ORION.',
    'goals': <String>[],
    'milestones': <Map<String, dynamic>>[],
    'inventory': <String>[],
    'notes': 'Historical record. Connect it to ORION only on purpose.',
    'resources': <Map<String, dynamic>>[],
    'related': <String>[],
    'tags': ['electronics'],
  },
  kProjectAuralis: {
    'title': 'Auralis',
    'status': 'idea',
    'description': 'An exploratory music app concept about listening, discovery and personal libraries.',
    'goals': <String>[],
    'milestones': <Map<String, dynamic>>[],
    'inventory': <String>[],
    'notes': 'Kept in the ideas archive.',
    'resources': <Map<String, dynamic>>[],
    'related': <String>[],
    'tags': ['music', 'apps'],
  },
};

/// Non-sensitive identity details from the brief. Private fields (birth,
/// family, schools, other names) start empty for Harry to fill in himself.
const seedIdentity = <String, dynamic>{
  'v2': true,
  'name': 'Harry George Phillips',
  'preferredLanguage': 'English',
  'languages': 'English, Hindi, Bhojpuri, Malayalam, Bengali, Marathi',
  'region': 'Kerala, India',
  'interests':
      'Literature, poetry, psychology, human behaviour, AI, science, technology, electronics, programming, philosophy, art, history, music, business, financial literacy, mysteries and unfamiliar subjects',
  'creative':
      'Poetry, creative writing, storytelling, open mic, poetry recitation, hosting events, radio and audio storytelling, fantasy and classic literature, Bollywood and Hollywood, photography, drawing, painting, pottery, visual design',
  'goals':
      'Consistency, time management, organisation, technical knowledge, creative discipline, communication, financial literacy, project execution, intellectual independence, self-understanding. Gradually, without turning everything into a target.',
  'ambitions': 'AI engineering, software development, electronics, automation, product development, technology entrepreneurship, creative media',
  'about': '',
  'values': '',
  'workingOn': '',
  'music': '',
  'communication': '',
  'otherNames': '',
  'birth': '',
  'background': '',
  'education': '',
  'family': '',
  'shareBasics': true,
  'shareInterests': true,
  'shareGoals': true,
  'shareBackground': false,
  'shareFamily': false,
};

/// Creates missing seeds and upgrades 0.1 data. Safe to call on every start.
Future<void> ensureSeeds(Store store) async {
  for (final e in seedProjects.entries) {
    if (store.get(e.key) == null) await store.seed(RecType.project, e.value, id: e.key);
  }

  final id = store.get(kIdentityId);
  if (id == null) {
    await store.seed(RecType.identity, seedIdentity, id: kIdentityId);
  } else if (id.data['v2'] != true) {
    // 0.1 identity: keep every answer the person gave; honour their old
    // "let Claude use this" choice for every section.
    final old = id.data;
    final keep = <String, dynamic>{
      for (final e in old.entries)
        if (e.value is String && (e.value as String).trim().isNotEmpty) e.key: (e.value as String).trim(),
    };
    if (keep['places'] != null && keep['background'] == null) keep['background'] = keep['places'];
    if (keep['threads'] != null) keep['interests'] = keep['threads'];
    keep
      ..remove('places')
      ..remove('threads');
    final share = old['shareWithClaude'] == true;
    await store.edit(
      kIdentityId,
      {...seedIdentity, ...keep, 'shareBasics': share, 'shareInterests': share, 'shareGoals': share},
      reason: 'upgrade',
      deleted: false,
    );
  }

  // Aspirations became projects. The old records stay as they were.
  for (final a in store.list(RecType.aspiration)) {
    final pid = 'project-${a.id}';
    if (store.get(pid) != null) continue;
    await store.seed(RecType.project, {
      'title': a.title.isEmpty ? 'Goal' : a.title,
      'status': 'active',
      'description': '${a.data['why'] ?? ''}',
      'goals': <String>[],
      'milestones': a.data['milestones'] is List ? a.data['milestones'] : <Map<String, dynamic>>[],
      'inventory': <String>[],
      'notes': '${a.data['horizon'] ?? ''}'.isEmpty ? '' : 'Target ${a.data['horizon']}',
      'resources': <Map<String, dynamic>>[],
      'related': <String>[],
      'tags': a.tags,
    }, id: pid);
  }
}
