import 'package:eidos/core/beats.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const page = 'Dear diary,\n'
      'The rain came exactly when the last bell rang, like it had been waiting outside the gate all day.\n'
      'Everyone ran. I didn\'t.\n'
      'Kuch baatein explain nahi hoti, bas feel hoti hain.';

  test('splits a page into timed beats', () {
    final beats = splitBeats(page);
    expect(beats.first.text, 'Dear diary,');
    expect(beats.first.start, 0);
    for (var i = 1; i < beats.length; i++) {
      expect(beats[i].start, closeTo(beats[i - 1].start + beats[i - 1].duration, 1e-9));
    }
    expect(beats.every((b) => b.duration >= 1.5), isTrue);
  });

  test('slower pace makes a longer reel', () {
    double total(double wps) => splitBeats(page, wordsPerSecond: wps).fold(0.0, (a, b) => a + b.duration);
    expect(total(1.8), greaterThan(total(3.0)));
  });

  test('reel fit labels', () {
    expect(reelFit(0), 'Empty');
    expect(reelFit(25), 'Fits a 30s reel');
    expect(reelFit(59), 'Fits a 60s reel');
    expect(reelFit(91), 'Over 90s · split into 2 parts');
  });

  test('clock formatting', () {
    expect(clock(0), '0:00');
    expect(clock(61.4), '1:01');
  });

  test('word count', () {
    expect(wordCount('  one  two\nthree '), 3);
  });
}
