#!/usr/bin/env python3
"""Applies EIDOS's native Android and iOS settings.

`flutter create` generates android/ and ios/ in CI. This script patches them,
so every native setting is reviewed in one place. It is idempotent: run it
after `flutter create`, and again after `flutter build ios --config-only`
(which generates the Podfile).

Android: permissions, notification receivers, MainActivity (a
FlutterFragmentActivity, needed for biometrics, with the eidos/system channel
for battery and auto-start settings), minSdk 24, core library desugaring.
iOS: usage descriptions (microphone, camera, photos, Face ID), background
fetch, iOS 14 deployment target, AppDelegate with background-task wiring.
"""
import pathlib
import plistlib
import re
import shutil
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
ANDROID = ROOT / "android"
IOS = ROOT / "ios"
ICONS = ROOT / "assets/icon"
BUNDLE_NAME = "EIDOS"
IOS_TARGET = "14.0"

ANDROID_PERMISSIONS = [
    "INTERNET",
    "ACCESS_NETWORK_STATE",
    "RECORD_AUDIO",
    "CAMERA",
    "USE_BIOMETRIC",
    "USE_FINGERPRINT",
    "POST_NOTIFICATIONS",
    "RECEIVE_BOOT_COMPLETED",
    "VIBRATE",
    "WAKE_LOCK",
    # Reminders ring at the exact minute. USE_EXACT_ALARM is granted on
    # install on Android 13+; SCHEDULE_EXACT_ALARM covers Android 12.
    "USE_EXACT_ALARM",
    # One-tap "let EIDOS run in the background", so phones that stop apps
    # (vivo, OPPO, Xiaomi) keep reminders.
    "REQUEST_IGNORE_BATTERY_OPTIMIZATIONS",
]

# Permissions only needed on older Android versions: (name, maxSdkVersion).
ANDROID_PERMISSIONS_UP_TO = [
    ("SCHEDULE_EXACT_ALARM", 32),
]

MAIN_ACTIVITY = """package {package}

import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity: needed by local_auth for biometrics.
class MainActivity : FlutterFragmentActivity() {{
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {{
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "eidos/system").setMethodCallHandler {{ call, result ->
            when (call.method) {{
                "batteryUnrestricted" -> {{
                    val pm = getSystemService(POWER_SERVICE) as PowerManager
                    result.success(pm.isIgnoringBatteryOptimizations(packageName))
                }}
                "askBatteryUnrestricted" -> result.success(
                    open(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))) || openAppSettings()
                )
                "openAppSettings" -> result.success(openAppSettings())
                "openAutostart" -> {{
                    val opened = AUTOSTART.any {{ (pkg, cls) -> open(Intent().setComponent(ComponentName(pkg, cls))) }}
                    if (!opened) openAppSettings()
                    result.success(opened)
                }}
                "manufacturer" -> result.success(Build.MANUFACTURER ?: "")
                else -> result.notImplemented()
            }}
        }}
    }}

    private fun open(intent: Intent): Boolean = try {{
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
        true
    }} catch (e: Exception) {{
        false
    }}

    private fun openAppSettings(): Boolean =
        open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))

    companion object {{
        // Makers' auto-start / background lists. Each is tried in turn; most
        // phones have one of them.
        private val AUTOSTART = listOf(
            "com.vivo.permissionmanager" to "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
            "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager",
            "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity",
            "com.coloros.safecenter" to "com.coloros.safecenter.permission.startup.StartupAppListActivity",
            "com.coloros.safecenter" to "com.coloros.safecenter.startupapp.StartupAppListActivity",
            "com.oppo.safe" to "com.oppo.safe.permission.startup.StartupAppListActivity",
            "com.miui.securitycenter" to "com.miui.permcenter.autostart.AutoStartManagementActivity",
            "com.huawei.systemmanager" to "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
            "com.oneplus.security" to "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity",
        )
    }}
}}
"""

AUTOSTART_PACKAGES = [
    "com.vivo.permissionmanager",
    "com.iqoo.secure",
    "com.coloros.safecenter",
    "com.oppo.safe",
    "com.miui.securitycenter",
    "com.huawei.systemmanager",
    "com.oneplus.security",
]

NOTIFICATION_RECEIVERS = """        <receiver android:exported="false" android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver" />
        <receiver android:exported="false" android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED"/>
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED"/>
                <action android:name="android.intent.action.QUICKBOOT_POWERON" />
                <action android:name="com.htc.intent.action.QUICKBOOT_POWERON"/>
            </intent-filter>
        </receiver>
"""

ADAPTIVE_ICON = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
"""

ICON_BACKGROUND = """<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">#0B0C0F</color>
</resources>
"""

# Launch screen: plain black, so the drawn intro begins on the same black
# with no flash of white and no icon in between. Android 12+ shows the app
# icon on its splash unless it is given a blank one.
LAUNCH_BACKGROUND = """<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:drawable="@android:color/black" />
</layer-list>
"""

SPLASH_BLANK = """<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">
    <solid android:color="#00000000" />
    <size android:width="1dp" android:height="1dp" />
</shape>
"""


def launch_styles(normal_parent: str, v31: bool) -> str:
    splash = (
        """        <item name="android:windowSplashScreenBackground">#000000</item>
        <item name="android:windowSplashScreenAnimatedIcon">@drawable/splash_blank</item>
"""
        if v31
        else ""
    )
    return f"""<?xml version="1.0" encoding="utf-8"?>
<resources>
    <!-- While EIDOS starts: black, the first frame of the intro. -->
    <style name="LaunchTheme" parent="@android:style/Theme.Black.NoTitleBar">
        <item name="android:windowBackground">@drawable/launch_background</item>
{splash}    </style>
    <!-- Behind the app while it runs. -->
    <style name="NormalTheme" parent="{normal_parent}">
        <item name="android:windowBackground">?android:colorBackground</item>
    </style>
</resources>
"""


# Release signing: used when android/key.properties exists (CI writes it from
# repository secrets); otherwise the debug key is used.
# In build.gradle.kts, `java` names the Java plugin extension, so the class
# is imported at the top of the file instead of written as java.util.Properties.
SIGNING_IMPORT = "import java.util.Properties\n"

SIGNING_PROPS = """
val eidosKeys = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
"""

SIGNING_CONFIG = """    signingConfigs {
        create("eidosRelease") {
            if (!eidosKeys.isEmpty()) {
                storeFile = file(eidosKeys.getProperty("storeFile"))
                storePassword = eidosKeys.getProperty("storePassword")
                keyAlias = eidosKeys.getProperty("keyAlias")
                keyPassword = eidosKeys.getProperty("keyPassword")
            }
        }
    }

"""

APP_DELEGATE = """import Flutter
import UIKit
import UserNotifications
#if canImport(workmanager_apple)
import workmanager_apple
#elseif canImport(workmanager)
import workmanager
#endif

// Generated by tool/configure_native.py. Edit that script, not this file.
@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    #if canImport(workmanager_apple) || canImport(workmanager)
    // Lets plugins (database, secure storage, network) run in background sync.
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    #endif
    // Background App Refresh: iOS decides when; EIDOS asks for about hourly.
    UIApplication.shared.setMinimumBackgroundFetchInterval(TimeInterval(60 * 60))
    // Show planner reminders while the app is open.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
"""


QUERIES = """    <queries>
        <intent>
            <action android:name="android.speech.RecognitionService" />
        </intent>
        <intent>
            <action android:name="android.intent.action.VIEW" />
            <data android:scheme="https" />
        </intent>
""" + "".join(f'        <package android:name="{p}" />\n' for p in AUTOSTART_PACKAGES) + """    </queries>
"""


def log(msg: str) -> None:
    print(f"[configure_native] {msg}")


def fail(msg: str) -> None:
    print(f"[configure_native] ERROR: {msg}", file=sys.stderr)
    sys.exit(1)


def patch_android() -> None:
    if not ANDROID.exists():
        log("android/ not found, skipping")
        return

    manifest = ANDROID / "app/src/main/AndroidManifest.xml"
    if not manifest.exists():
        fail(f"{manifest} missing")
    s = manifest.read_text()
    m = re.search(r"<manifest[^>]*>\n?", s)
    if not m:
        fail("no <manifest> tag in AndroidManifest.xml")
    perms = "".join(
        f'    <uses-permission android:name="android.permission.{p}"/>\n'
        for p in ANDROID_PERMISSIONS
        if f'android.permission.{p}"' not in s
    ) + "".join(
        f'    <uses-permission android:name="android.permission.{p}" android:maxSdkVersion="{m}"/>\n'
        for p, m in ANDROID_PERMISSIONS_UP_TO
        if f'android.permission.{p}"' not in s
    )
    s = s[: m.end()] + perms + s[m.end():]
    s = re.sub(r'android:label="[^"]*"', f'android:label="{BUNDLE_NAME}"', s, count=1)
    if "android.speech.RecognitionService" not in s:
        # Package visibility (Android 11+): speech recognition for spoken
        # notes, and web links opened from the Vault and SOUND.
        s, n = re.subn(r"(\n\s*<application)", "\n" + QUERIES.rstrip("\n") + "\\1", s, count=1)
        if n == 0:
            fail("no <application> in AndroidManifest.xml")
    if "ScheduledNotificationReceiver" not in s:
        if "</application>" not in s:
            fail("no </application> in AndroidManifest.xml")
        s = s.replace("</application>", NOTIFICATION_RECEIVERS + "    </application>", 1)
    manifest.write_text(s)
    log("AndroidManifest.xml: permissions, label, queries, notification receivers")

    main_src = ANDROID / "app/src/main"
    activities = list(main_src.rglob("MainActivity.kt")) + list(main_src.rglob("MainActivity.java"))
    if not activities:
        fail("MainActivity not found")
    for a in activities:
        t = a.read_text()
        m = re.search(r"^package\s+([\w.]+)", t, re.M)
        if not m:
            fail(f"{a}: no package line")
        if a.suffix == ".java":
            fail("MainActivity.java: EIDOS expects the Kotlin template")
        a.write_text(MAIN_ACTIVITY.format(package=m.group(1)))
        log(f"{a.relative_to(ROOT)}: FlutterFragmentActivity + eidos/system channel")

    kts = ANDROID / "app/build.gradle.kts"
    groovy = ANDROID / "app/build.gradle"
    if kts.exists():
        g = kts.read_text()
        g = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 24", g)
        if "isCoreLibraryDesugaringEnabled" not in g:
            g, n = re.subn(r"compileOptions\s*\{", "compileOptions {\n        isCoreLibraryDesugaringEnabled = true", g, count=1)
            if n == 0:
                fail("compileOptions block not found in build.gradle.kts")
        if "desugar_jdk_libs" not in g:
            g += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'
        if "import java.util.Properties" not in g:
            g = SIGNING_IMPORT + g
        if "eidosKeys" not in g:
            g, n = re.subn(r"\n(android\s*\{)", "\n" + SIGNING_PROPS + "\n\\1", g, count=1)
            if n == 0:
                fail("android { block not found in build.gradle.kts")
            g, n = re.subn(r"(\n\s*buildTypes\s*\{)", "\n" + SIGNING_CONFIG.rstrip("\n") + "\\1", g, count=1)
            if n == 0:
                fail("buildTypes block not found in build.gradle.kts")
            g = g.replace(
                'signingConfig = signingConfigs.getByName("debug")',
                'signingConfig = if (eidosKeys.isEmpty()) signingConfigs.getByName("debug") else signingConfigs.getByName("eidosRelease")',
            )
        kts.write_text(g)
        log("app/build.gradle.kts: minSdk 24, core library desugaring, release signing")
    elif groovy.exists():
        g = groovy.read_text()
        g = re.sub(r"minSdk(Version)?\s*=?\s*flutter\.minSdkVersion", "minSdkVersion 24", g)
        if "coreLibraryDesugaringEnabled" not in g:
            g, n = re.subn(r"compileOptions\s*\{", "compileOptions {\n        coreLibraryDesugaringEnabled true", g, count=1)
            if n == 0:
                fail("compileOptions block not found in build.gradle")
        if "desugar_jdk_libs" not in g:
            g += "\ndependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'\n}\n"
        groovy.write_text(g)
        log("app/build.gradle: minSdk 24, core library desugaring")
    else:
        fail("no app/build.gradle(.kts)")

    res = ANDROID / "app/src/main/res"
    copied = 0
    for src in (ICONS / "android").glob("mipmap-*/*.png"):
        dest = res / src.parent.name / src.name
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, dest)
        copied += 1
    if copied:
        (res / "mipmap-anydpi-v26").mkdir(parents=True, exist_ok=True)
        (res / "mipmap-anydpi-v26/ic_launcher.xml").write_text(ADAPTIVE_ICON)
        (res / "values").mkdir(parents=True, exist_ok=True)
        (res / "values/ic_launcher_background.xml").write_text(ICON_BACKGROUND)
        log(f"launcher icon: {copied} files + adaptive icon")

    for folder in ("drawable", "drawable-v21"):
        (res / folder).mkdir(parents=True, exist_ok=True)
        (res / folder / "launch_background.xml").write_text(LAUNCH_BACKGROUND)
    (res / "drawable/splash_blank.xml").write_text(SPLASH_BLANK)
    for folder, parent, v31 in (
        ("values", "@android:style/Theme.Light.NoTitleBar", False),
        ("values-night", "@android:style/Theme.Black.NoTitleBar", False),
        ("values-v31", "@android:style/Theme.Light.NoTitleBar", True),
        ("values-night-v31", "@android:style/Theme.Black.NoTitleBar", True),
    ):
        (res / folder).mkdir(parents=True, exist_ok=True)
        (res / folder / "styles.xml").write_text(launch_styles(parent, v31))
    log("launch screen: black, no splash icon (Android 12+)")


def patch_ios() -> None:
    if not IOS.exists():
        log("ios/ not found, skipping")
        return

    plist_path = IOS / "Runner/Info.plist"
    if not plist_path.exists():
        fail(f"{plist_path} missing")
    with plist_path.open("rb") as f:
        info = plistlib.load(f)
    info["CFBundleDisplayName"] = BUNDLE_NAME
    info["NSMicrophoneUsageDescription"] = "EIDOS records voice notes and narration in Voice Studio."
    info["NSCameraUsageDescription"] = "EIDOS takes photos and short videos for your Visual Diary."
    info["NSPhotoLibraryUsageDescription"] = "EIDOS adds the photos and videos you choose to your Visual Diary."
    info["NSPhotoLibraryAddUsageDescription"] = "EIDOS can save photos you export back to your library."
    info["NSFaceIDUsageDescription"] = "EIDOS uses Face ID to unlock the app and your Vault."
    info["NSSpeechRecognitionUsageDescription"] = "EIDOS turns what you say into text when you speak a note in Voice Studio."
    modes = set(info.get("UIBackgroundModes", []))
    modes.add("fetch")
    info["UIBackgroundModes"] = sorted(modes)
    info["LSSupportsOpeningDocumentsInPlace"] = False
    info["UIFileSharingEnabled"] = False
    with plist_path.open("wb") as f:
        plistlib.dump(info, f)
    log("Info.plist: display name, usage descriptions, background fetch")

    pbx = IOS / "Runner.xcodeproj/project.pbxproj"
    if pbx.exists():
        t = pbx.read_text()
        t = re.sub(r"IPHONEOS_DEPLOYMENT_TARGET = [\d.]+;", f"IPHONEOS_DEPLOYMENT_TARGET = {IOS_TARGET};", t)
        pbx.write_text(t)
        log(f"project.pbxproj: deployment target {IOS_TARGET}")

    podfile = IOS / "Podfile"
    if podfile.exists():
        p = podfile.read_text()
        p, n = re.subn(r"^#?\s*platform :ios, '[\d.]+'", f"platform :ios, '{IOS_TARGET}'", p, flags=re.M)
        if n == 0:
            p = f"platform :ios, '{IOS_TARGET}'\n" + p
        podfile.write_text(p)
        log(f"Podfile: platform :ios, '{IOS_TARGET}'")
    else:
        log("Podfile not generated yet (run again after `flutter build ios --config-only`)")

    iconset = IOS / "Runner/Assets.xcassets/AppIcon.appiconset"
    if iconset.exists():
        n = 0
        for src in (ICONS / "ios").glob("*.png"):
            dest = iconset / src.name
            if dest.exists():
                shutil.copyfile(src, dest)
                n += 1
        log(f"app icon: {n} sizes")

    storyboard = IOS / "Runner/Base.lproj/LaunchScreen.storyboard"
    if storyboard.exists():
        t = storyboard.read_text()
        t, n = re.subn(
            r'<color key="backgroundColor"[^>]*/>',
            '<color key="backgroundColor" red="0.0" green="0.0" blue="0.0" alpha="1" colorSpace="custom" customColorSpace="sRGB"/>',
            t,
        )
        if n == 0:
            t, n = re.subn(
                r'(<view key="view"[^>]*>)',
                '\\1\n                        <color key="backgroundColor" red="0.0" green="0.0" blue="0.0" alpha="1" colorSpace="custom" customColorSpace="sRGB"/>',
                t,
                count=1,
            )
        storyboard.write_text(t)
        log(f"LaunchScreen.storyboard: black ({n} colour{'s' if n != 1 else ''})")

    delegate = IOS / "Runner/AppDelegate.swift"
    if not delegate.exists():
        fail(f"{delegate} missing")
    delegate.write_text(APP_DELEGATE)
    log("AppDelegate.swift: background fetch, plugin registrant, notifications")


if __name__ == "__main__":
    targets = set(sys.argv[1:]) or {"android", "ios"}
    if "android" in targets:
        patch_android()
    if "ios" in targets:
        patch_ios()
    log("done")
