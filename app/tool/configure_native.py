#!/usr/bin/env python3
"""Applies EPISTO's Android build settings to the Gradle files that
`flutter create` generates in CI.

The manifest, MainActivity (a FlutterFragmentActivity, for the app lock's
fingerprint prompt), launcher icon, launch screen and notification icon are
committed under android/app/src/main, so they are reviewed like any other
code. Only the generated Gradle file is patched here:

* minSdk 28 (Android 9): passkeys need it.
* Core library desugaring: flutter_local_notifications needs it.
* Release signing from android/key.properties when that file exists (CI
  writes it from repository secrets). Without it the debug key is used and
  the APK is re-signed afterwards with tool/apk_sign.py.

Idempotent: safe to run twice. Fails loudly when the template has changed
shape, so a build never silently skips a setting.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
APP = ROOT / "android" / "app"

SIGNING_IMPORT = "import java.util.Properties\n"

SIGNING_PROPS = """
val epistoKeys = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
"""

SIGNING_CONFIG = """    signingConfigs {
        create("epistoRelease") {
            if (!epistoKeys.isEmpty()) {
                storeFile = file(epistoKeys.getProperty("storeFile"))
                storePassword = epistoKeys.getProperty("storePassword")
                keyAlias = epistoKeys.getProperty("keyAlias")
                keyPassword = epistoKeys.getProperty("keyPassword")
            }
        }
    }

"""


def log(msg: str) -> None:
    print(f"[configure_native] {msg}")


def fail(msg: str) -> None:
    print(f"[configure_native] ERROR: {msg}", file=sys.stderr)
    sys.exit(1)


def patch_kts(path: pathlib.Path) -> None:
    g = path.read_text()

    g, n = re.subn(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 28", g)
    if n == 0 and not re.search(r"minSdk\s*=\s*(2[89]|[3-9]\d)\b", g):
        fail("could not set minSdk 28 in build.gradle.kts")

    if "isCoreLibraryDesugaringEnabled" not in g:
        g, n = re.subn(r"compileOptions\s*\{", "compileOptions {\n        isCoreLibraryDesugaringEnabled = true", g, count=1)
        if n == 0:
            fail("compileOptions block not found in build.gradle.kts")
    if "desugar_jdk_libs" not in g:
        g += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'

    # In build.gradle.kts `java` names the Java plugin extension, so the
    # class is imported at the top instead of written as java.util.Properties.
    if "import java.util.Properties" not in g:
        g = SIGNING_IMPORT + g
    if "epistoKeys" not in g:
        g, n = re.subn(r"\n(android\s*\{)", "\n" + SIGNING_PROPS + "\n\\1", g, count=1)
        if n == 0:
            fail("android { block not found in build.gradle.kts")
        g, n = re.subn(r"(\n\s*buildTypes\s*\{)", "\n" + SIGNING_CONFIG.rstrip("\n") + "\\1", g, count=1)
        if n == 0:
            fail("buildTypes block not found in build.gradle.kts")
        before = g
        g = g.replace(
            'signingConfig = signingConfigs.getByName("debug")',
            'signingConfig = if (epistoKeys.isEmpty()) signingConfigs.getByName("debug") else signingConfigs.getByName("epistoRelease")',
        )
        if g == before:
            fail("release build type no longer signs with the debug key; update the signing patch")

    path.write_text(g)
    log("app/build.gradle.kts: minSdk 28, core library desugaring, release signing")


def patch_groovy(path: pathlib.Path) -> None:
    g = path.read_text()
    g = re.sub(r"minSdk(Version)?\s*=?\s*flutter\.minSdkVersion", "minSdkVersion 28", g)
    if "coreLibraryDesugaringEnabled" not in g:
        g, n = re.subn(r"compileOptions\s*\{", "compileOptions {\n        coreLibraryDesugaringEnabled true", g, count=1)
        if n == 0:
            fail("compileOptions block not found in build.gradle")
    if "desugar_jdk_libs" not in g:
        g += "\ndependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'\n}\n"
    path.write_text(g)
    log("app/build.gradle: minSdk 28, core library desugaring (no release signing in the Groovy template)")


GRADLE_PROPS = (
    "# EPISTO (tool/configure_native.py): Gradle with bounded memory and no\n"
    "# daemon left behind, so the Android emulator that runs after the builds in\n"
    "# CI keeps enough of the machine (it died mid-test before, most likely for memory).\n"
    "org.gradle.jvmargs=-Xmx3g -XX:MaxMetaspaceSize=1g -XX:+HeapDumpOnOutOfMemoryError\n"
    "org.gradle.daemon=false\n"
    "kotlin.compiler.execution.strategy=in-process\n"
)


def patch_gradle_properties(path: pathlib.Path) -> None:
    keep = []
    if path.exists():
        for line in path.read_text().splitlines():
            if line.startswith(("org.gradle.jvmargs=", "org.gradle.daemon=", "kotlin.compiler.execution.strategy=")):
                continue
            if line.startswith("# EPISTO (tool/configure_native.py)") or line.startswith("# daemon left behind") or line.startswith("# CI keeps enough"):
                continue
            keep.append(line)
    path.write_text("\n".join(keep).rstrip("\n") + "\n" + GRADLE_PROPS)
    log("gradle.properties: 3 GB heap, no daemon, Kotlin compiled in-process")


DEBUG_NETWORK = """<?xml version="1.0" encoding="utf-8"?>
<!-- Debug builds only (on-device tests in CI): plain HTTP to an EPISTO server
     on the machine running the emulator (10.0.2.2). Release builds keep
     Android's default: HTTPS only. Written by tool/configure_native.py. -->
<network-security-config>
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="false">10.0.2.2</domain>
        <domain includeSubdomains="false">localhost</domain>
        <domain includeSubdomains="false">127.0.0.1</domain>
    </domain-config>
</network-security-config>
"""


def patch_debug_network(app: pathlib.Path) -> None:
    """Lets debug builds reach a local test server over plain HTTP."""
    xml = app / "src/debug/res/xml/network_security_config.xml"
    xml.parent.mkdir(parents=True, exist_ok=True)
    xml.write_text(DEBUG_NETWORK)
    manifest = app / "src/debug/AndroidManifest.xml"
    if not manifest.exists():
        manifest.write_text('<manifest xmlns:android="http://schemas.android.com/apk/res/android">\n</manifest>\n')
    m = manifest.read_text()
    if "networkSecurityConfig" not in m:
        m = m.replace("</manifest>", '    <application android:networkSecurityConfig="@xml/network_security_config" />\n</manifest>')
        manifest.write_text(m)
    if 'android:networkSecurityConfig="@xml/network_security_config"' not in manifest.read_text():
        fail("could not add the debug network security config")
    main_manifest = (app / "src/main/AndroidManifest.xml").read_text()
    if "networkSecurityConfig" in main_manifest or "usesCleartextTraffic" in main_manifest:
        fail("the main (release) manifest must not change the network security settings")
    log("debug builds: plain HTTP allowed to 10.0.2.2 / localhost only (release: HTTPS only)")


def main() -> None:
    patch_gradle_properties(ROOT / "android" / "gradle.properties")
    patch_debug_network(APP)
    kts = APP / "build.gradle.kts"
    groovy = APP / "build.gradle"
    if kts.exists():
        patch_kts(kts)
    elif groovy.exists():
        patch_groovy(groovy)
    else:
        fail("android/app/build.gradle(.kts) not found: run `flutter create --platforms android .` first")

    manifest = APP / "src/main/AndroidManifest.xml"
    m = manifest.read_text()
    for perm in ("CAMERA", "RECORD_AUDIO", "POST_NOTIFICATIONS"):
        if f'android.permission.{perm}"' not in m:
            fail(f"AndroidManifest.xml lost the {perm} permission")
    log("AndroidManifest.xml: committed version checked")

    # The fingerprint prompt of the app lock needs a FragmentActivity.
    activity = APP / "src/main/kotlin/app/episto/MainActivity.kt"
    if not activity.exists() or "FlutterFragmentActivity()" not in activity.read_text():
        fail("MainActivity.kt must be the committed FlutterFragmentActivity (app lock fingerprint prompt)")
    for other in (APP / "src/main").rglob("MainActivity.*"):
        if other != activity:
            fail(f"a second MainActivity was generated: {other}")
    log("MainActivity.kt: committed FlutterFragmentActivity checked")
    log("done")


if __name__ == "__main__":
    main()
