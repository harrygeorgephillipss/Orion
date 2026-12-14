import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../design/async_view.dart';
import '../../design/motion.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Your profile (no arguments), someone's profile by account id, or by a
/// username / Episto ID from a link.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.accountId, this.handle});
  final String? accountId;
  final String? handle;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Key _key = UniqueKey();
  String? _relationship;

  bool get _isTab => widget.accountId == null && widget.handle == null;

  Future<Profile> _load() {
    final repo = AppScope.read(context).repo;
    if (widget.handle != null) return repo.lookup(widget.handle!);
    return repo.profile(widget.accountId ?? repo.myId);
  }

  @override
  Widget build(BuildContext context) {
    final body = AsyncView<Profile>(
      key: _key,
      load: _load,
      builder: (context, profile, reload) => _ProfileBody(
        profile: profile,
        isTab: _isTab,
        relationship: _relationship ?? profile.relationship,
        onRelationship: (r) => setState(() => _relationship = r),
        onEdited: () => setState(() => _key = UniqueKey()),
      ),
    );
    // As a section: see-through (the sections' background is drawn behind
    // all five), fading at the top and above the tab bar.
    if (_isTab) return Scaffold(backgroundColor: const Color(0x00000000), body: SafeArea(bottom: false, child: EpTabBody(child: body)));
    return Scaffold(appBar: AppBar(), body: body);
  }
}

class _ProfileBody extends StatelessWidget {
  const _ProfileBody({required this.profile, required this.isTab, required this.relationship, required this.onRelationship, required this.onEdited});
  final Profile profile;
  final bool isTab;
  final String relationship;
  final ValueChanged<String> onRelationship;
  final VoidCallback onEdited;

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final state = AppScope.of(context);
    final repo = state.repo;
    final a = profile.account;
    final self = relationship == 'self';
    final limited = profile.access == 'limited';

    Future<void> act(Future<void> Function() f) async {
      try {
        await f();
      } catch (e) {
        if (context.mounted) showToast(context, describeError(e));
      }
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 120),
      children: [
        SizedBox(
          height: 150,
          child: Stack(children: [
            Positioned.fill(
              bottom: 42,
              child: Container(
                color: p.surface,
                child: CustomPaint(painter: _ArcsPainter(p.border)),
              ),
            ),
            Positioned(
              left: EpSpace.xl,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(color: p.ground, shape: BoxShape.circle),
                child: EpAvatar(id: a.id, name: a.displayName, size: EpSize.avatarXL - 8),
              ),
            ),
            if (isTab)
              Positioned(
                right: EpSpace.s,
                top: EpSpace.s,
                child: EpIconButton(icon: Icons.settings_outlined, label: 'Settings', filled: true, onPressed: () => context.push('/settings')),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(EpSpace.xl, EpSpace.m, EpSpace.xl, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(a.displayName, style: EpType.title.copyWith(color: p.ink)),
              const SizedBox(height: 4),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: EpSpace.s,
                runSpacing: 6,
                children: [
                  Text('@${a.username}', style: EpType.callout.copyWith(color: p.secondary)),
                  Semantics(
                    container: true,
                    button: true,
                    label: 'Copy Episto ID ${a.epistoId}',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: a.epistoId));
                        showToast(context, 'Episto ID copied');
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(a.epistoId, style: EpType.footnote.copyWith(color: p.ink, fontWeight: FontWeight.w600, letterSpacing: 0.5)),
                          const SizedBox(width: 6),
                          Icon(Icons.content_copy_rounded, size: 13, color: p.secondary),
                        ]),
                      ),
                    ),
                  ),
                ],
              ),
              if (profile.pinnedNote != null) ...[
                const SizedBox(height: EpSpace.m),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: p.raised,
                    borderRadius: const BorderRadius.only(topLeft: Radius.circular(14), topRight: Radius.circular(14), bottomRight: Radius.circular(14), bottomLeft: Radius.circular(4)),
                  ),
                  child: Text(profile.pinnedNote!, style: EpType.subhead.copyWith(color: p.ink)),
                ),
              ],
              if (profile.bio.isNotEmpty) ...[
                const SizedBox(height: EpSpace.m),
                Text(profile.bio, style: EpType.callout.copyWith(color: p.tertiary)),
              ],
              if (limited) ...[
                const SizedBox(height: EpSpace.l),
                EpNotice(icon: Icons.lock_outline_rounded, text: 'This profile is visible to connections only.'),
              ],
              const SizedBox(height: EpSpace.l),
              if (self)
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      style: _tight,
                      onPressed: () async {
                        await context.push('/edit-profile');
                        onEdited();
                      },
                      child: const _OneLine('Edit profile'),
                    ),
                  ),
                  const SizedBox(width: EpSpace.s),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => act(() async {
                        final inv = await repo.invite();
                        await Clipboard.setData(ClipboardData(text: 'Find me on EPISTO: ${inv.url} (Episto ID ${inv.epistoId})'));
                        if (context.mounted) showToast(context, 'Invitation link copied');
                      }),
                      style: _tight,
                      child: const _OneLine('Share profile'),
                    ),
                  ),
                ])
              else
                Row(children: [
                  Expanded(
                    child: FilledButton(
                      style: _tight,
                      onPressed: () => act(() async {
                        final c = await repo.openDirect(a.id);
                        if (context.mounted) context.push('/chat/${c.id}');
                      }),
                      child: const _OneLine('Message'),
                    ),
                  ),
                  const SizedBox(width: EpSpace.s),
                  Expanded(
                    child: OutlinedButton(
                      style: _tight,
                      onPressed: relationship == 'connected' || relationship == 'request_sent'
                          ? null
                          : () => act(() async => onRelationship(await repo.connect(a.id))),
                      child: _OneLine(switch (relationship) {
                        'connected' => 'Connected',
                        'request_sent' => 'Requested',
                        'request_received' => 'Accept request',
                        _ => 'Connect',
                      }),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'More',
                    onSelected: (v) => act(() async {
                      if (v == 'block') {
                        await repo.block(a.id);
                        if (context.mounted) showToast(context, '${a.displayName} is blocked');
                        onRelationship('blocked');
                      } else if (v == 'report') {
                        await repo.report('account', a.id, 'other');
                        if (context.mounted) showToast(context, 'Reported. Thank you.');
                      }
                    }),
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'report', child: Text('Report')),
                      PopupMenuItem(value: 'block', child: Text('Block')),
                    ],
                  ),
                ]),
              if (!self && profile.mutualInterests.isNotEmpty) ...[
                const SizedBox(height: EpSpace.l),
                Text('You both like ${profile.mutualInterests.join(', ')}', style: EpType.footnote.copyWith(color: p.secondary)),
              ],
              if (profile.interests.isNotEmpty) ...[
                const SizedBox(height: EpSpace.l),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final i in profile.interests)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(border: Border.all(color: p.border), borderRadius: BorderRadius.circular(14)),
                      child: Text(i, style: EpType.footnote.copyWith(color: p.ink)),
                    ),
                ]),
              ],
              if (!limited) ...[
                const SizedBox(height: EpSpace.l),
                Text('${profile.connectionCount} connections', style: EpType.footnote.copyWith(color: p.secondary)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ArcsPainter extends CustomPainter {
  _ArcsPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = color;
    final c = Offset(size.width * 0.82, size.height * 0.1);
    for (final r in [40.0, 70.0, 100.0, 130.0]) {
      canvas.drawCircle(c, r, paint);
    }
  }

  @override
  bool shouldRepaint(_ArcsPainter old) => old.color != color;
}

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final TextEditingController _name;
  late final TextEditingController _bio;
  late final Set<String> _interests;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final me = AppScope.read(context).me;
    _name = TextEditingController(text: me?.account.displayName ?? '');
    _bio = TextEditingController(text: me?.bio ?? '');
    _interests = {...?me?.interests};
  }

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final state = AppScope.read(context);
    setState(() => _busy = true);
    try {
      await state.repo.updateProfile(displayName: _name.text.trim(), bio: _bio.text.trim());
      await state.repo.setInterests(_interests.toList());
      await state.refreshMe();
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) showToast(context, describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = EpPalette.of(context);
    final repo = AppScope.of(context).repo;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit profile'),
        actions: [TextButton(onPressed: _busy ? null : _save, child: const Text('Save')), const SizedBox(width: EpSpace.s)],
      ),
      body: ListView(
        padding: const EdgeInsets.all(EpSpace.l),
        children: [
          TextField(controller: _name, maxLength: 50, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(hintText: 'Display name')),
          TextField(controller: _bio, maxLength: 300, maxLines: 4, minLines: 2, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'Bio')),
          const SizedBox(height: EpSpace.s),
          Text('Interests — Discover uses only these to suggest people and Circles', style: EpType.footnote.copyWith(color: p.secondary, fontWeight: FontWeight.w500)),
          const SizedBox(height: EpSpace.s),
          AsyncView<List<String>>(
            load: repo.interestCatalog,
            builder: (context, catalog, reload) => Wrap(spacing: EpSpace.s, runSpacing: EpSpace.s, children: [
              for (final i in {...catalog, ..._interests})
                EpChip(
                  label: i,
                  outlined: true,
                  selected: _interests.contains(i),
                  onTap: () => setState(() {
                    if (_interests.contains(i)) {
                      _interests.remove(i);
                    } else if (_interests.length < 20) {
                      _interests.add(i);
                    }
                  }),
                ),
            ]),
          ),
        ],
      ),
    );
  }
}

/// Buttons side by side keep their words on one line: less padding, and the
/// words shrink a little rather than break on narrow phones.
final ButtonStyle _tight = ButtonStyle(padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 10)));

class _OneLine extends StatelessWidget {
  const _OneLine(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, softWrap: false));
}
