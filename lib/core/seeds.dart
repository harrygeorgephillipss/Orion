import 'record.dart';
import 'store.dart';

/// Starting data. Fixed ids, so every device (and every re-run) creates each
/// item at most once, and a deleted seed stays deleted. Seeds are written with
/// [Store.seed]: a real edit from any device replaces them during sync
/// without producing conflict copies.
///
/// Earlier versions started with three example projects. Harry asked for his
/// project details to be removed, so they are no longer created, and copies
/// already on a phone are removed when the app starts.
const retiredProjectSeeds = ['project-orion', 'project-firex', 'project-auralis'];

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
  for (final id in retiredProjectSeeds) {
    final r = store.get(id);
    if (r == null || r.deleted) continue;
    if (r.syncedVersion > 0) {
      // Other devices know it: a tombstone (hidden from Trash) tells them too.
      await store.delete(id);
    } else {
      await store.purge(id);
    }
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
