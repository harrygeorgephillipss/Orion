import 'package:eidos/core/conflict.dart';
import 'package:flutter_test/flutter_test.dart';

SyncMeta m({
  int v = 1,
  int at = 1000,
  String dev = 'a',
  bool del = false,
  bool dirty = false,
  int synced = 0,
  String fp = 'x',
}) =>
    SyncMeta(version: v, updatedAt: at, deviceId: dev, deleted: del, dirty: dirty, syncedVersion: synced, fingerprint: fp);

void main() {
  group('decide()', () {
    test('a record new to this device is inserted', () {
      expect(decide(null, m()).outcome, SyncOutcome.insert);
    });

    test('unchanged local takes a newer remote', () {
      expect(decide(m(v: 2), m(v: 3, fp: 'y')).outcome, SyncOutcome.takeRemote);
    });

    test('unchanged local ignores an older remote', () {
      expect(decide(m(v: 3), m(v: 2, fp: 'y')).outcome, SyncOutcome.ignore);
    });

    test('local edit ignores a remote it already knew about', () {
      expect(decide(m(v: 3, dirty: true, synced: 2), m(v: 2)).outcome, SyncOutcome.ignore);
    });

    test('identical edits on two devices converge', () {
      final d = decide(m(v: 2, dirty: true, synced: 1, fp: 'z'), m(v: 2, dev: 'b', fp: 'z'));
      expect(d.outcome, SyncOutcome.converged);
    });

    test('the later local edit wins, is re-versioned, and the remote is kept as a copy', () {
      final d = decide(
        m(v: 2, at: 2000, dirty: true, synced: 1, fp: 'L'),
        m(v: 2, at: 1500, dev: 'b', fp: 'R'),
      );
      expect(d.outcome, SyncOutcome.localWins);
      expect(d.keepLoserCopy, isTrue);
      expect(d.nextVersion, 3);
    });

    test('the later remote edit wins and the local edit is kept as a copy', () {
      final d = decide(
        m(v: 2, at: 1500, dirty: true, synced: 1, fp: 'L'),
        m(v: 3, at: 2000, dev: 'b', fp: 'R'),
      );
      expect(d.outcome, SyncOutcome.remoteWins);
      expect(d.keepLoserCopy, isTrue);
    });

    test('a timestamp tie is broken the same way on both devices', () {
      // Device A's view.
      final onA = decide(
        m(v: 2, at: 1000, dev: 'device-a', dirty: true, synced: 1, fp: 'A'),
        m(v: 2, at: 1000, dev: 'device-b', fp: 'B'),
      );
      // Device B's view of the same pair.
      final onB = decide(
        m(v: 2, at: 1000, dev: 'device-b', dirty: true, synced: 1, fp: 'B'),
        m(v: 2, at: 1000, dev: 'device-a', fp: 'A'),
      );
      expect(onA.outcome, SyncOutcome.remoteWins); // B's edit wins on A
      expect(onB.outcome, SyncOutcome.localWins); // B's edit wins on B
    });

    test('an edit beats a deletion made elsewhere', () {
      final d = decide(m(v: 2, dirty: true, synced: 1, fp: 'L'), m(v: 3, dev: 'b', del: true, fp: 'R'));
      expect(d.outcome, SyncOutcome.localWins);
      expect(d.keepLoserCopy, isFalse);
      expect(d.nextVersion, 4);
    });

    test('a local deletion gives way to an edit made elsewhere', () {
      final d = decide(m(v: 2, dirty: true, synced: 1, del: true, fp: 'L'), m(v: 2, dev: 'b', fp: 'R'));
      expect(d.outcome, SyncOutcome.remoteWins);
      expect(d.keepLoserCopy, isFalse);
    });
  });

  group('fingerprintOf()', () {
    test('ignores map key order', () {
      expect(
        fingerprintOf({'a': 1, 'b': [1, {'c': 2, 'd': 3}]}),
        fingerprintOf({'b': [1, {'d': 3, 'c': 2}], 'a': 1}),
      );
    });

    test('changes when content changes', () {
      expect(fingerprintOf({'body': 'rain'}), isNot(fingerprintOf({'body': 'Rain'})));
    });

    test('is 16 hex characters', () {
      expect(fingerprintOf({'x': 'y'}), matches(RegExp(r'^[0-9a-f]{16}$')));
    });
  });
}
