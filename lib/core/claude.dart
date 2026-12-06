import 'dart:convert';

import 'package:http/http.dart' as http;

import 'cloud.dart';
import 'keystore.dart';
import 'prefs.dart';
import 'record.dart';
import 'store.dart';

class ChatTurn {
  const ChatTurn(this.role, this.text);
  final String role; // 'user' | 'assistant'
  final String text;
  Map<String, dynamic> toJson() => {'role': role, 'content': text};
}

class ClaudeError implements Exception {
  ClaudeError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Claude inside EIDOS. Two routes, same behaviour on Android and iOS:
/// * Cloud: the `claude` Supabase Edge Function holds the API key server-side.
/// * Direct: the person's own API key, kept in Keychain/Keystore on this device.
class ClaudeService {
  ClaudeService(this.prefs, this.keys, this.store);

  final Prefs prefs;
  final KeyStore keys;
  final Store store;

  static const defaultModel = 'claude-sonnet-5-5';

  String get model {
    final m = prefs.get('claude_model').trim();
    return m.isEmpty ? defaultModel : m;
  }

  /// auto | cloud | direct
  String get mode => prefs.get('claude_mode', 'auto');
  bool get cloudReady => CloudConfig.client?.auth.currentUser != null;

  Future<bool> hasDirectKey() async => ((await keys.read('anthropic_key')) ?? '').isNotEmpty;

  /// The person's identity, only when they've allowed it.
  String identityContext() {
    final id = store.get(kIdentityId);
    if (id == null || id.deleted || id.data['shareWithClaude'] != true) return '';
    final d = id.data;
    final lines = <String>[];
    void add(String label, Object? v) {
      final s = v is List ? v.join(', ') : (v ?? '').toString();
      if (s.trim().isNotEmpty) lines.add('$label: ${s.trim()}');
    }

    add('Name', d['name']);
    add('About', d['about']);
    add('Languages', d['languages']);
    add('Places', d['places']);
    add('Values', d['values']);
    add('Interests and threads', d['threads']);
    add('Working on', d['workingOn']);
    if (lines.isEmpty) return '';
    return 'About the person you are helping (shared by them):\n${lines.join('\n')}';
  }

  Future<String> ask({
    required String system,
    required List<ChatTurn> turns,
    int maxTokens = 900,
    bool withIdentity = true,
  }) async {
    final sys = [system, if (withIdentity) identityContext()].where((s) => s.trim().isNotEmpty).join('\n\n');
    final msgs = turns.map((t) => t.toJson()).toList();
    final m = mode;

    if (m != 'direct' && cloudReady) {
      final res = await CloudConfig.client!.functions.invoke(
        'claude',
        body: {'system': sys, 'messages': msgs, 'max_tokens': maxTokens, 'model': model},
      );
      final data = res.data;
      if (data is Map && data['text'] is String) return (data['text'] as String).trim();
      throw ClaudeError(data is Map && data['error'] != null ? '${data['error']}' : 'Claude gave no answer.');
    }
    if (m == 'cloud') throw ClaudeError('Sign in to EIDOS Cloud to use Claude through your project.');

    final key = await keys.read('anthropic_key');
    if (key == null || key.isEmpty) {
      throw ClaudeError('Add your Anthropic API key in You › Claude, or sign in to EIDOS Cloud.');
    }
    final r = await http
        .post(
          Uri.parse('https://api.anthropic.com/v1/messages'),
          headers: {
            'x-api-key': key,
            'anthropic-version': '2023-06-01',
            'content-type': 'application/json',
          },
          body: jsonEncode({
            'model': model,
            'max_tokens': maxTokens,
            if (sys.isNotEmpty) 'system': sys,
            'messages': msgs,
          }),
        )
        .timeout(const Duration(seconds: 90));
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode != 200) {
      final msg = (j is Map && j['error'] is Map) ? '${(j['error'] as Map)['message']}' : 'Claude returned ${r.statusCode}.';
      throw ClaudeError(msg);
    }
    final blocks = (j is Map && j['content'] is List) ? j['content'] as List : const [];
    return blocks
        .whereType<Map>()
        .where((b) => b['type'] == 'text')
        .map((b) => '${b['text']}')
        .join()
        .trim();
  }
}

/// Prompts shared by the writing modules.
class Prompts {
  static const reader =
      'You are the honest second reader for a young writer from Kerala, India, who writes poems, diary pages '
      'and stories in English and Hinglish (Hindi in Roman script). Be specific and kind, never flattering.';

  static const actions = <String, String>{
    'Honest read':
        'Reply in plain text, under 130 words, in three labelled parts. What lands: quote the strongest line and say why. '
            'What is weak: one or two specific problems. Try tonight: one concrete five-minute edit.',
    'Rhymes':
        'Give rhymes for the final word of the piece. Plain text, three lines. English: 8 rhymes or near-rhymes. '
            'Hinglish: 8 Hindi or Urdu words in Roman script. Try: one new line in the piece\'s mood ending with one of them.',
    'Tighten':
        'Tighten the piece. Keep the voice, the English/Hinglish mix, the line breaks and the meaning. Cut filler and '
            'sharpen weak images. Return only the revised piece.',
    'Teaser':
        'The writer turns pages into narrated Instagram Reels. Reply with three lines. Teaser: the single line most likely '
            'to stop someone scrolling, quoted exactly. Caption: under 25 words. Tags: 6 hashtags.',
  };

  static const journalReflect =
      'Read this journal entry. In under 90 words, reflect back one thing you notice (without diagnosing or advising), '
      'then ask one gentle question that could help tomorrow\'s entry. Plain text.';

  static const milestones =
      'Break this aspiration into 5 concrete milestones a student could start this month. Return exactly 5 lines, '
      'one milestone per line, no numbering, no extra text.';
}
