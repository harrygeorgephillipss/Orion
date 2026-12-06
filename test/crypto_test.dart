import 'dart:convert';

import 'package:eidos/core/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AES-GCM round trip and layout (nonce | ciphertext | mac)', () async {
    final box = CryptoBox(await CryptoBox.newKey());
    final clear = utf8.encode('Kuch baatein unsaid hi achhi lagti hain');
    final sealed = await box.encrypt(clear);
    expect(sealed.length, clear.length + CryptoBox.nonceLength + CryptoBox.macLength);
    expect(await box.decrypt(sealed), clear);
  });

  test('every encryption uses a fresh nonce', () async {
    final box = CryptoBox(await CryptoBox.newKey());
    final a = await box.encrypt([1, 2, 3]);
    final b = await box.encrypt([1, 2, 3]);
    expect(a, isNot(b));
  });

  test('tampering is detected', () async {
    final box = CryptoBox(await CryptoBox.newKey());
    final sealed = await box.encrypt(utf8.encode('vault'));
    sealed[sealed.length - 1] ^= 1;
    await expectLater(box.decrypt(sealed), throwsA(anything));
  });

  test('JSON helpers preserve structure', () async {
    final box = CryptoBox(await CryptoBox.newKey());
    final data = {'title': 'x', 'tags': ['a'], 'n': 3, 'nested': {'ok': true}};
    expect(await box.decryptJson(await box.encryptJson(data)), data);
  });

  test('a second device unwraps the same data key with the passphrase', () async {
    final key = await CryptoBox.newKey();
    final salt = KeyWrap.randomBytes(16);
    final wrapped = await KeyWrap.wrap(key, 'correct horse battery', salt, 1000);
    expect(await KeyWrap.unwrap(wrapped, 'correct horse battery', salt, 1000), key);
  });

  test('a wrong passphrase fails', () async {
    final key = await CryptoBox.newKey();
    final salt = KeyWrap.randomBytes(16);
    final wrapped = await KeyWrap.wrap(key, 'correct horse battery', salt, 1000);
    await expectLater(KeyWrap.unwrap(wrapped, 'wrong horse battery', salt, 1000), throwsA(anything));
  });

  test('sameBytes compares content', () {
    expect(sameBytes([1, 2, 3], [1, 2, 3]), isTrue);
    expect(sameBytes([1, 2, 3], [1, 2, 4]), isFalse);
    expect(sameBytes([1, 2], [1, 2, 3]), isFalse);
  });
}
