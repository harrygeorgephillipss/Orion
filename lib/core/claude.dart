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

  /// True when a request could be sent right now.
  Future<bool> available() async => (mode != 'direct' && cloudReady) || (mode != 'cloud' && await hasDirectKey());

  /// The person's identity: only the sections they let Claude use. Wellbeing
  /// is never part of this; it is added per conversation, by choice.
  String identityContext() {
    final id = store.get(kIdentityId);
    if (id == null || id.deleted) return '';
    final d = id.data;
    final lines = <String>[];
    void add(String label, Object? v) {
      final s = v is List ? v.join(', ') : (v ?? '').toString();
      if (s.trim().isNotEmpty) lines.add('$label: ${s.trim()}');
    }

    bool on(String k, bool fallback) => d[k] is bool ? d[k] as bool : fallback;
    final legacy = d['shareWithClaude'] == true;
    if (on('shareBasics', legacy)) {
      add('Name', d['name']);
      add('About', d['about']);
      add('Region', d['region']);
      add('Languages', d['languages']);
      add('Preferred language', d['preferredLanguage']);
      add('How they like to be spoken to', d['communication']);
    }
    if (on('shareInterests', legacy)) {
      add('Interests', d['interests'] ?? d['threads']);
      add('Creative interests', d['creative']);
      add('Music preferences', d['music']);
    }
    if (on('shareGoals', legacy)) {
      add('Values', d['values']);
      add('Wants to develop', d['goals']);
      add('Ambitions', d['ambitions']);
      add('Working on now', d['workingOn']);
    }
    if (on('shareBackground', false)) {
      add('Other names', d['otherNames']);
      add('Background', d['background'] ?? d['places']);
      add('Education', d['education']);
    }
    if (on('shareFamily', false)) add('Family', d['family']);
    if (lines.isEmpty) return '';
    return 'About the person you are helping (shared by them; never assume beyond this):\n${lines.join('\n')}';
  }

  /// The person's own standing instructions for Claude (empty unless they write some).
  String get instructions => '${store.get(kSettingsId)?.data['instructions'] ?? ''}'.trim();

  Future<String> ask({
    required String system,
    required List<ChatTurn> turns,
    int maxTokens = 900,
    bool withIdentity = true,
    bool withInstructions = true,
  }) async {
    final own = withInstructions && instructions.isNotEmpty ? 'The owner\'s own instructions for you:\n$instructions' : '';
    final sys = [system, own, if (withIdentity) identityContext()].where((s) => s.trim().isNotEmpty).join('\n\n');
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

/// The only standing instructions EIDOS gives Claude are about where it is
/// and what it may see. What to do is always written by the person: in each
/// request, and in their own optional instructions (Intelligence › Your
/// instructions), which start empty.
class Prompts {
  static const base =
      'You are Claude inside EIDOS, the private personal app of its owner. Use the EIDOS context given when it helps, '
      'and never invent facts about the owner. Reply in the language the owner uses.';

  /// For replies that are read aloud.
  static const spoken = 'Your reply will be read aloud: answer in plain sentences, with no lists, headings or markdown.';
}
