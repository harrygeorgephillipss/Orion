/// Splits a script into narration beats for reels and the teleprompter.
class Beat {
  const Beat(this.text, this.start, this.duration);
  final String text;
  final double start;
  final double duration;
}

int wordCount(String s) => RegExp(r'\S+').allMatches(s).length;

List<Beat> splitBeats(String text, {double wordsPerSecond = 2.4, double maxBeat = 6.5}) {
  final parts = RegExp(r'''[^.!?…\n]+[.!?…]*["'”’)]*''')
      .allMatches(text.replaceAll('\r', ''))
      .map((m) => m.group(0)!.trim())
      .where((s) => s.replaceAll(RegExp(r'''[\s.,!?…"'”’()\-]+'''), '').isNotEmpty)
      .toList();
  final grouped = <String>[];
  var cur = <String>[];
  var words = 0;
  for (final s in parts) {
    final w = wordCount(s);
    if (cur.isNotEmpty && (words + w) / wordsPerSecond > maxBeat) {
      grouped.add(cur.join(' '));
      cur = <String>[];
      words = 0;
    }
    cur.add(s);
    words += w;
  }
  if (cur.isNotEmpty) grouped.add(cur.join(' '));

  var t = 0.0;
  final out = <Beat>[];
  for (final g in grouped) {
    final d = wordCount(g) / wordsPerSecond + 0.4;
    final dur = d < 1.5 ? 1.5 : d;
    out.add(Beat(g, t, dur));
    t += dur;
  }
  return out;
}

String reelFit(double seconds) {
  if (seconds <= 0) return 'Empty';
  if (seconds <= 30) return 'Fits a 30s reel';
  if (seconds <= 60) return 'Fits a 60s reel';
  if (seconds <= 90) return 'Fits a 90s reel';
  return 'Over 90s · split into ${(seconds / 60).ceil()} parts';
}

String clock(double seconds) {
  final s = seconds.round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}
