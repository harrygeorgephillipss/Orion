import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_state.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Shown once after sign-up (and after recovery): the only time the codes
/// are visible. The server stores only their hashes.
class RecoveryCodesScreen extends StatefulWidget {
  const RecoveryCodesScreen({super.key});

  @override
  State<RecoveryCodesScreen> createState() => _RecoveryCodesScreenState();
}

class _RecoveryCodesScreenState extends State<RecoveryCodesScreen> {
  bool _saved = false;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final p = EpPalette.of(context);
    final codes = state.pendingRecoveryCodes ?? const <String>[];
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(EpSpace.xxl),
          children: [
            Icon(Icons.shield_outlined, size: 36, color: p.ink),
            const SizedBox(height: EpSpace.l),
            Text('Save your recovery codes', style: EpType.title.copyWith(color: p.ink)),
            const SizedBox(height: EpSpace.m),
            Text(
              'If you lose every device with your passkey, one of these codes gets you back in. '
              'Each works once. Keep them somewhere safe and private — this is the only time they are shown.',
              style: EpType.callout.copyWith(color: p.secondary),
            ),
            const SizedBox(height: EpSpace.xxl),
            Container(
              padding: const EdgeInsets.all(EpSpace.l),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(EpRadius.medium)),
              child: GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                childAspectRatio: 4,
                children: [
                  for (final c in codes)
                    Center(child: SelectableText(c, style: TextStyle(fontFamily: 'monospace', fontSize: 16, letterSpacing: 1.5, color: p.ink))),
                ],
              ),
            ),
            const SizedBox(height: EpSpace.m),
            OutlinedButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: codes.join('\n')));
                showToast(context, 'Copied. Paste them somewhere private, then clear your clipboard.');
              },
              icon: const Icon(Icons.content_copy_rounded, size: 18),
              label: const Text('Copy all'),
            ),
            const SizedBox(height: EpSpace.l),
            CheckboxListTile(
              value: _saved,
              onChanged: (v) => setState(() => _saved = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('I have saved these codes'),
            ),
            const SizedBox(height: EpSpace.l),
            FilledButton(onPressed: _saved ? state.acknowledgeRecoveryCodes : null, child: const Text('Continue')),
          ],
        ),
      ),
    );
  }
}
