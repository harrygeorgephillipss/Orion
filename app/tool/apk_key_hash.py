#!/usr/bin/env python3
"""Reads `apksigner verify --print-certs` (or `keytool -printcert`) output and prints the one value
the EPISTO server needs for passkeys: the SHA-256 fingerprint of the APK's
signing certificate. The server derives the Android WebAuthn origin
(`android:apk-key-hash:…`) and assetlinks.json from it."""
import base64
import re
import sys

text = open(sys.argv[1]).read() if len(sys.argv) > 1 else sys.stdin.read()
# keytool prints "SHA256: AB:CD:…"; apksigner prints "SHA-256 digest: abcd…".
m = re.search(r'SHA-?256:\s*([0-9A-Fa-f]{2}(?::[0-9A-Fa-f]{2}){31})', text) \
    or re.search(r'SHA-256 digest:\s*([0-9A-Fa-f]{64})', text)
if not m:
    print('Could not find a SHA-256 certificate fingerprint in the signer output.')
    sys.exit(0)
hexfp = m.group(1).replace(':', '').upper()
fp = ':'.join(hexfp[i:i + 2] for i in range(0, 64, 2))
origin = 'android:apk-key-hash:' + base64.urlsafe_b64encode(bytes.fromhex(fp.replace(':', ''))).decode().rstrip('=')
print('### Passkey setup for this APK\n')
print('Add this environment variable to your EPISTO server '
      '(Render: your service → Environment), then redeploy:\n')
print('```')
print(f'EPISTO_ANDROID_CERT_SHA256={fp}')
print('```\n')
print(f'The server works out the Android passkey origin from it: `{origin}`')
