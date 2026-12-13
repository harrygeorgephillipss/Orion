import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

/// Only in builds for the emulator check (EPISTO_E2E): every time the
/// screen's accessibility labels change, they are written to the log with
/// their positions in screen pixels, as "EPISTO-SEM <n> <i> <count> <part>"
/// lines (base64 JSON, in parts: Android cuts a Flutter log line at about
/// 1000 characters). The test
/// driver (tool/drive.py) reads them to find buttons and fields by label and
/// taps them like a person. Never part of the build people install.
void startSemanticsProbe() {
  var last = '';
  var report = 0;
  Timer.periodic(const Duration(milliseconds: 600), (_) {
    final nodes = <List<Object>>[];
    for (final view in RendererBinding.instance.renderViews) {
      final root = view.owner?.semanticsOwner?.rootSemanticsNode;
      if (root != null) _collect(root, Matrix4.identity(), nodes);
    }
    final json = jsonEncode(nodes);
    if (json == last) return;
    last = json;
    // Numbered by time, so reports keep counting up after EPISTO restarts.
    report = math.max(report + 1, DateTime.now().millisecondsSinceEpoch);
    final data = base64Encode(utf8.encode(json));
    const size = 800;
    final count = math.max(1, (data.length / size).ceil());
    for (var i = 0; i < count; i++) {
      debugPrint('EPISTO-SEM $report $i $count ${data.substring(i * size, math.min(data.length, (i + 1) * size))}');
    }
  });
}

void _collect(SemanticsNode node, Matrix4 parent, List<List<Object>> out) {
  final transform = node.transform == null ? parent : (parent.clone()..multiply(node.transform!));
  if (node.isInvisible) return;
  final data = node.getSemanticsData();
  final label = [data.label, data.value, data.hint, data.tooltip].where((s) => s.isNotEmpty).join(' ').trim();
  final field = data.hasFlag(SemanticsFlag.isTextField);
  if (label.isNotEmpty || field) {
    final r = MatrixUtils.transformRect(transform, node.rect);
    out.add([label, r.left.round(), r.top.round(), r.right.round(), r.bottom.round(), field ? 1 : 0]);
  }
  node.visitChildren((child) {
    _collect(child, transform, out);
    return true;
  });
}
