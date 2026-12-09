import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// PBKDF2 with HMAC-SHA256 (RFC 8018, section 5.2), built on the HMAC of
/// package:crypto. test/pin_hash_test.dart checks it against the published
/// test vectors.
Uint8List pbkdf2Sha256(List<int> password, List<int> salt, int iterations, int length) {
  if (iterations < 1 || length < 1) throw ArgumentError('iterations and length must be at least 1');
  final hmac = Hmac(sha256, password);
  final out = Uint8List(length);
  var offset = 0;
  for (var block = 1; offset < length; block++) {
    final first = Uint8List(salt.length + 4)..setAll(0, salt);
    first[salt.length] = (block >> 24) & 0xff;
    first[salt.length + 1] = (block >> 16) & 0xff;
    first[salt.length + 2] = (block >> 8) & 0xff;
    first[salt.length + 3] = block & 0xff;
    var u = hmac.convert(first).bytes;
    final t = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < t.length; j++) {
        t[j] ^= u[j];
      }
    }
    final take = min(t.length, length - offset);
    out.setRange(offset, offset + take, t);
    offset += take;
  }
  return out;
}

/// Compares two byte lists in time that does not depend on where they differ.
bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// A PIN as EPISTO keeps it: never the digits, only a salted PBKDF2 hash.
class PinHash {
  const PinHash({required this.salt, required this.iterations, required this.hash, required this.length});

  final Uint8List salt;
  final int iterations;
  final Uint8List hash;

  /// How many digits the PIN has, so the lock screen can show that many dots.
  final int length;

  static const hashLength = 32;

  /// A new random 16-byte salt.
  static Uint8List newSalt([Random? random]) {
    final r = random ?? Random.secure();
    return Uint8List.fromList(List.generate(16, (_) => r.nextInt(256)));
  }

  static Uint8List derive(String pin, Uint8List salt, int iterations) => pbkdf2Sha256(utf8.encode(pin), salt, iterations, hashLength);

  bool matches(Uint8List derived) => sameBytes(derived, hash);

  Map<String, Object> toJson() => {
        'kdf': 'pbkdf2-sha256',
        'i': iterations,
        's': base64Encode(salt),
        'h': base64Encode(hash),
        'n': length,
      };

  static PinHash? fromJson(Object? raw) {
    if (raw is! Map) return null;
    try {
      if (raw['kdf'] != 'pbkdf2-sha256') return null;
      final iterations = raw['i'];
      final length = raw['n'];
      if (iterations is! int || length is! int || iterations < 1) return null;
      final salt = base64Decode(raw['s'] as String);
      final hash = base64Decode(raw['h'] as String);
      if (salt.isEmpty || hash.length != hashLength) return null;
      return PinHash(salt: salt, iterations: iterations, hash: hash, length: length);
    } catch (_) {
      return null;
    }
  }
}

/// A PIN is 4 to 8 digits.
bool isValidPin(String pin) => RegExp(r'^\d{4,8}$').hasMatch(pin);
