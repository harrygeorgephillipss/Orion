import 'dart:convert';
import 'dart:math';

import 'package:episto/core/lock/pin_hash.dart';
import 'package:flutter_test/flutter_test.dart';

String hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  // Published PBKDF2-HMAC-SHA256 test vectors (RFC 7914 §11 and the
  // widely used set derived from RFC 6070), also checked against Python's
  // hashlib.pbkdf2_hmac.
  test('PBKDF2-HMAC-SHA256 matches the published test vectors', () {
    expect(hex(pbkdf2Sha256(utf8.encode('password'), utf8.encode('salt'), 1, 32)),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b');
    expect(hex(pbkdf2Sha256(utf8.encode('password'), utf8.encode('salt'), 2, 32)),
        'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43');
    expect(hex(pbkdf2Sha256(utf8.encode('password'), utf8.encode('salt'), 4096, 32)),
        'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a');
    expect(hex(pbkdf2Sha256(utf8.encode('passwordPASSWORDpassword'), utf8.encode('saltSALTsaltSALTsaltSALTsaltSALTsalt'), 4096, 40)),
        '348c89dbcbd32b2f32d814b8116e84cf2b17347ebc1800181c4e2a1fb8dd53e1c635518c7dac47e9');
    expect(hex(pbkdf2Sha256(utf8.encode('passwd'), utf8.encode('salt'), 1, 64)),
        '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc49ca9cccf179b645991664b39d77ef317c71b845b1e30bd509112041d3a19783');
  });

  test('a PIN hash round-trips and only matches its own PIN', () {
    final salt = PinHash.newSalt(Random(7));
    final hash = PinHash(salt: salt, iterations: 50, hash: PinHash.derive('2580', salt, 50), length: 4);
    final back = PinHash.fromJson(jsonDecode(jsonEncode(hash.toJson())))!;
    expect(back.length, 4);
    expect(back.iterations, 50);
    expect(back.matches(PinHash.derive('2580', back.salt, back.iterations)), isTrue);
    expect(back.matches(PinHash.derive('2581', back.salt, back.iterations)), isFalse);
    // The stored form never contains the PIN.
    expect(jsonEncode(hash.toJson()).contains('2580'), isFalse);
    // A different salt gives a different hash for the same PIN.
    expect(hex(PinHash.derive('2580', PinHash.newSalt(Random(8)), 50)), isNot(hex(hash.hash)));
  });

  test('PINs are 4 to 8 digits', () {
    expect(isValidPin('1234'), isTrue);
    expect(isValidPin('12345678'), isTrue);
    expect(isValidPin('123'), isFalse);
    expect(isValidPin('123456789'), isFalse);
    expect(isValidPin('12a4'), isFalse);
    expect(sameBytes([1, 2, 3], [1, 2, 3]), isTrue);
    expect(sameBytes([1, 2, 3], [1, 2, 4]), isFalse);
    expect(sameBytes([1, 2], [1, 2, 3]), isFalse);
  });
}
