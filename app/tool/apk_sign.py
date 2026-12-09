#!/usr/bin/env python3
"""Sign an EPISTO APK with the release key, and check a signed APK.

GitHub Actions builds the APK. When the release key is not stored as a
repository secret, CI signs with a throwaway debug key, which changes on every
build (so a new build cannot install over the old one). This script re-signs
that APK with the EPISTO release key on a trusted machine, using APK Signature
Scheme v2 (Android 7 and later; EPISTO needs Android 9, API 28). The ZIP
entries are not touched, so their alignment is kept. Any old signing block is
replaced.

    EPISTO_KEYSTORE_PASSWORD=... tool/apk_sign.py sign in.apk out.apk episto-release.p12
    tool/apk_sign.py verify out.apk

The keystore must be PKCS#12 (keytool's default). `verify` checks the
signature and the content digest; the CI workflow android.yml also checks
the result with Google's apksigner and installs it on an emulator.

Needs the `cryptography` package. No key material is stored in the repository.
"""
import hashlib
import os
import struct
import sys

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, padding, rsa
from cryptography.hazmat.primitives.serialization import pkcs12

V2_BLOCK_ID = 0x7109871A
PADDING_ID = 0x42726577
MAGIC = b"APK Sig Block 42"
CHUNK = 1 << 20
RSA_PKCS1_SHA256 = 0x0103
ECDSA_SHA256 = 0x0201


def u32(n: int) -> bytes:
    return struct.pack("<I", n)


def u64(n: int) -> bytes:
    return struct.pack("<Q", n)


def lp(b: bytes) -> bytes:
    return u32(len(b)) + b


def read_lp(b: bytes, p: int) -> tuple[bytes, int]:
    n = struct.unpack_from("<I", b, p)[0]
    if p + 4 + n > len(b):
        raise ValueError("length-prefixed field runs past its container")
    return b[p + 4 : p + 4 + n], p + 4 + n


def read_seq(b: bytes) -> list[bytes]:
    out, p = [], 0
    while p < len(b):
        item, p = read_lp(b, p)
        out.append(item)
    return out


def sections(apk: bytes):
    """Returns (zip entries, central directory, end record, signing block or None)."""
    eocd = apk.rfind(b"PK\x05\x06", max(0, len(apk) - 65557))
    if eocd < 0:
        raise ValueError("not a ZIP file")
    if eocd + 22 + struct.unpack_from("<H", apk, eocd + 20)[0] != len(apk):
        raise ValueError("unexpected data after the ZIP end record")
    cd_size, cd_off = struct.unpack_from("<II", apk, eocd + 12)
    if cd_off + cd_size != eocd:
        raise ValueError("the central directory does not end at the end record")
    entries_end, block = cd_off, None
    if apk[cd_off - 16 : cd_off] == MAGIC:
        size = struct.unpack_from("<Q", apk, cd_off - 24)[0]
        start = cd_off - size - 8
        if start < 0 or struct.unpack_from("<Q", apk, start)[0] != size:
            raise ValueError("damaged APK signing block")
        entries_end, block = start, apk[start:cd_off]
    return apk[:entries_end], apk[cd_off:eocd], apk[eocd:], block


def with_cd_offset(eocd: bytes, off: int) -> bytes:
    return eocd[:16] + u32(off) + eocd[20:]


def content_digest(entries: bytes, cd: bytes, eocd: bytes) -> bytes:
    """CHUNKED_SHA256 over the three signed sections."""
    eocd = with_cd_offset(eocd, len(entries))
    digests = []
    for part in (entries, cd, eocd):
        for i in range(0, len(part), CHUNK):
            c = part[i : i + CHUNK]
            digests.append(hashlib.sha256(b"\xa5" + u32(len(c)) + c).digest())
    return hashlib.sha256(b"\x5a" + u32(len(digests)) + b"".join(digests)).digest()


def block_pairs(block: bytes) -> dict[int, bytes]:
    pairs, p, end = {}, 8, len(block) - 24
    while p < end:
        n = struct.unpack_from("<Q", block, p)[0]
        pid = struct.unpack_from("<I", block, p + 8)[0]
        pairs[pid] = block[p + 12 : p + 8 + n]
        p += 8 + n
    if p != end:
        raise ValueError("damaged APK signing block pairs")
    return pairs


def sign(src: str, dst: str, keystore: str, password: str) -> None:
    apk = open(src, "rb").read()
    entries, cd, eocd, _old = sections(apk)
    key, cert, _ = pkcs12.load_key_and_certificates(open(keystore, "rb").read(), password.encode())
    if key is None or cert is None:
        raise SystemExit("the keystore has no key and certificate")
    if isinstance(key, rsa.RSAPrivateKey):
        alg = RSA_PKCS1_SHA256
        do_sign = lambda data: key.sign(data, padding.PKCS1v15(), hashes.SHA256())  # noqa: E731
    elif isinstance(key, ec.EllipticCurvePrivateKey):
        alg = ECDSA_SHA256
        do_sign = lambda data: key.sign(data, ec.ECDSA(hashes.SHA256()))  # noqa: E731
    else:
        raise SystemExit("only RSA and EC keys are supported")

    digest = content_digest(entries, cd, eocd)
    cert_der = cert.public_bytes(serialization.Encoding.DER)
    public_key = cert.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    signed_data = lp(lp(u32(alg) + lp(digest))) + lp(lp(cert_der)) + lp(b"")
    signer = lp(signed_data) + lp(lp(u32(alg) + lp(do_sign(signed_data)))) + lp(public_key)
    v2 = lp(lp(signer))

    pairs = u64(len(v2) + 4) + u32(V2_BLOCK_ID) + v2
    # Pad the block to a multiple of 4096 bytes, as apksigner does.
    total = len(pairs) + 32
    if total % 4096:
        pad = 4096 - total % 4096
        if pad < 12:
            pad += 4096
        pairs += u64(pad - 8) + u32(PADDING_ID) + bytes(pad - 12)
    size = len(pairs) + 24
    block = u64(size) + pairs + u64(size) + MAGIC

    out = entries + block + cd + with_cd_offset(eocd, len(entries) + len(block))
    with open(dst, "wb") as f:
        f.write(out)


def verify(path: str) -> str:
    """Checks the v2 signature. Returns the signing certificate's SHA-256."""
    apk = open(path, "rb").read()
    entries, cd, eocd, block = sections(apk)
    if block is None:
        raise SystemExit("no APK signing block: the APK is not v2-signed")
    pairs = block_pairs(block)
    if V2_BLOCK_ID not in pairs:
        raise SystemExit("no v2 signature in the signing block")
    signers = read_seq(read_lp(pairs[V2_BLOCK_ID], 0)[0])
    if len(signers) != 1:
        raise SystemExit(f"expected one signer, found {len(signers)}")
    signer = signers[0]
    signed_data, p = read_lp(signer, 0)
    sigs, p = read_lp(signer, p)
    public_key_der, p = read_lp(signer, p)
    public_key = serialization.load_der_public_key(public_key_der)

    digests_seq, q = read_lp(signed_data, 0)
    certs_seq, q = read_lp(signed_data, q)
    read_lp(signed_data, q)
    cert = x509.load_der_x509_certificate(read_seq(certs_seq)[0])
    if cert.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo) != public_key_der:
        raise SystemExit("the certificate does not match the public key")

    expected = content_digest(entries, cd, eocd)
    checked = False
    for s in read_seq(sigs):
        alg = struct.unpack_from("<I", s, 0)[0]
        sig = read_lp(s, 4)[0]
        if alg == RSA_PKCS1_SHA256:
            public_key.verify(sig, signed_data, padding.PKCS1v15(), hashes.SHA256())
        elif alg == ECDSA_SHA256:
            public_key.verify(sig, signed_data, ec.ECDSA(hashes.SHA256()))
        else:
            continue
        for d in read_seq(digests_seq):
            if struct.unpack_from("<I", d, 0)[0] == alg:
                if read_lp(d, 4)[0] != expected:
                    raise SystemExit("content digest mismatch: the APK was changed after signing")
                checked = True
    if not checked:
        raise SystemExit("no supported signature was checked")
    return hashlib.sha256(cert.public_bytes(serialization.Encoding.DER)).hexdigest()


def main() -> None:
    if len(sys.argv) == 5 and sys.argv[1] == "sign":
        pw = os.environ.get("EPISTO_KEYSTORE_PASSWORD") or os.environ.get("ANDROID_KEYSTORE_PASSWORD")
        if not pw:
            raise SystemExit("set EPISTO_KEYSTORE_PASSWORD")
        sign(sys.argv[2], sys.argv[3], sys.argv[4], pw)
        print("signed:", sys.argv[3], "certificate SHA-256:", verify(sys.argv[3]))
    elif len(sys.argv) == 3 and sys.argv[1] == "verify":
        print("v2 signature verified; certificate SHA-256:", verify(sys.argv[2]))
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
