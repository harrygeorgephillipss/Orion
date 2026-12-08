#!/usr/bin/env python3
"""Applies EPISTO's Android build settings to the Gradle files that
`flutter create` generates in CI:

* minSdk 28 (Android 9) — passkeys need it.
* Release signing from environment variables when a keystore is provided,
  so the APK signature (and therefore the passkey origin) stays stable.

The script is idempotent and fails loudly if signing can't be set up, so a
build never silently falls back to a throwaway key when a real one was given.
"""
import os
import re
import sys
from pathlib import Path

app = Path(__file__).resolve().parent.parent / 'android' / 'app'
kts = app / 'build.gradle.kts'
groovy = app / 'build.gradle'
path = kts if kts.exists() else groovy
if not path.exists():
    sys.exit('android/app/build.gradle(.kts) not found — run `flutter create --platforms=android .` first')

src = path.read_text()
is_kts = path.suffix == '.kts'
changed = []

# 1. Minimum SDK
pattern = r'minSdk\s*=\s*flutter\.minSdkVersion' if is_kts else r'minSdkVersion\s+flutter\.minSdkVersion'
src, n = re.subn(pattern, 'minSdk = 28' if is_kts else 'minSdkVersion 28', src)
if n:
    changed.append('minSdk 28')
elif not re.search(r'minSdk(?:Version)?\s*=?\s*(2[89]|[3-9]\d)\b', src):
    print('::warning::Could not set minSdk; passkeys need Android 9 (API 28) or newer.')

# 2. Release signing (only when a keystore is available)
keystore = os.environ.get('EPISTO_KEYSTORE_PATH')
if keystore and 'EPISTO_KEYSTORE_PATH' not in src:
    if is_kts:
        block = '''    signingConfigs {
        create("release") {
            storeFile = file(System.getenv("EPISTO_KEYSTORE_PATH"))
            storePassword = System.getenv("EPISTO_KEYSTORE_PASSWORD")
            keyAlias = System.getenv("EPISTO_KEY_ALIAS")
            keyPassword = System.getenv("EPISTO_KEY_PASSWORD")
        }
    }

'''
        debug_ref = r'signingConfig\s*=\s*signingConfigs(?:\.getByName\("debug"\)|\["debug"\])'
        release_ref = 'signingConfig = signingConfigs.getByName("release")'
    else:
        block = '''    signingConfigs {
        release {
            storeFile file(System.getenv("EPISTO_KEYSTORE_PATH"))
            storePassword System.getenv("EPISTO_KEYSTORE_PASSWORD")
            keyAlias System.getenv("EPISTO_KEY_ALIAS")
            keyPassword System.getenv("EPISTO_KEY_PASSWORD")
        }
    }

'''
        debug_ref = r'signingConfig\s+signingConfigs\.debug'
        release_ref = 'signingConfig signingConfigs.release'

    m = re.search(r'^[ \t]*buildTypes\s*\{', src, re.M)
    if not m:
        sys.exit(f'Could not find buildTypes in {path}')
    src = src[:m.start()] + block + src[m.start():]

    src, n = re.subn(debug_ref, release_ref, src)
    if n == 0:
        # The template changed shape: add the line inside buildTypes { release { … } }.
        m = re.search(r'buildTypes\s*\{\s*(?:getByName\("release"\)|release)\s*\{', src)
        if not m:
            sys.exit('Could not point the release build at the release signing config')
        src = src[:m.end()] + '\n            ' + release_ref + src[m.end():]
    changed.append('release signing from EPISTO_KEYSTORE_PATH')
elif not keystore:
    print('::warning::No signing key configured. The APK uses a throwaway debug key, '
          'so passkeys will not verify against your server. See docs/DEPLOYMENT.md.')

path.write_text(src)
print(f'Patched {path.name}: ' + (', '.join(changed) if changed else 'nothing to change'))
