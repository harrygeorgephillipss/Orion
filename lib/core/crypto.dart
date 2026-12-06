import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// AES-256-GCM sealing with a random 96-bit nonce per message.
/// Output layout: nonce (12) | ciphertext | MAC (16). Identical on Android
/// and iOS, so data sealed on one platform opens on the other.
class CryptoBox {
  CryptoBox(List<int> keyBytes)
      : keyBytes = List<int>.unmodifiable(keyBytes),
        _key = SecretKey(List<int>.of(keyBytes));

  final List<int> keyBytes;
  final SecretKey _key;
  static final AesGcm _aes = AesGcm.with256bits();
  static const nonceLength = 12;
  static const macLength = 16;

  Future<Uint8List> encrypt(List<int> clear) async {
    final box = await _aes.encrypt(clear, secretKey: _key);
    return Uint8List.fromList(box.concatenation());
  }

  Future<List<int>> decrypt(List<int> sealed) async {
    final box = SecretBox.fromConcatenation(sealed, nonceLength: nonceLength, macLength: macLength);
    return _aes.decrypt(box, secretKey: _key);
  }

  Future<Uint8List> encryptJson(Map<String, dynamic> m) => encrypt(utf8.encode(jsonEncode(m)));

  Future<Map<String, dynamic>> decryptJson(List<int> sealed) async {
    final clear = await decrypt(sealed);
    return (jsonDecode(utf8.decode(clear)) as Map).cast<String, dynamic>();
  }

  static Future<List<int>> newKey() async {
    final k = await AesGcm.with256bits().newSecretKey();
    return k.extractBytes();
  }
}

/// Envelope encryption for sync: the random data key is wrapped with a key
/// derived from the person's sync passphrase (PBKDF2-HMAC-SHA256). The server
/// only ever stores the wrapped key, never the passphrase or the data key.
class KeyWrap {
  static const defaultIterations = 120000;

  static List<int> randomBytes(int n) {
    final r = Random.secure();
    return List<int>.generate(n, (_) => r.nextInt(256));
  }

  static Future<List<int>> derive(String passphrase, List<int> salt, int iterations) {
    final s = List<int>.of(salt);
    return Isolate.run(() async {
      final pbkdf2 = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256);
      final k = await pbkdf2.deriveKeyFromPassword(password: passphrase, nonce: s);
      return k.extractBytes();
    });
  }

  static Future<String> wrap(List<int> dataKey, String passphrase, List<int> salt, int iterations) async {
    final kek = await derive(passphrase, salt, iterations);
    return base64Encode(await CryptoBox(kek).encrypt(dataKey));
  }

  /// Throws if the passphrase is wrong (the MAC check fails).
  static Future<List<int>> unwrap(String wrapped, String passphrase, List<int> salt, int iterations) async {
    final kek = await derive(passphrase, salt, iterations);
    return CryptoBox(kek).decrypt(base64Decode(wrapped));
  }
}

bool sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
