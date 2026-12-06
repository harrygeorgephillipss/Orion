# Building EIDOS for Android

Android builds work on Windows, macOS or Linux, or entirely on GitHub with no computer at all.

## A. From your phone (GitHub Actions), the easiest way

1. Push to `main`, or open **Actions › EIDOS · build and test › Run workflow**.
2. When the **Android** job is green, open the run and download **eidos-android-apk**.
3. On the phone, open the APK and allow "Install unknown apps" for your browser or file manager if asked. EIDOS installs as **EIDOS**.

**Signing.** When the repository has the secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD` and `ANDROID_KEY_ALIAS`, every APK is signed with the same EIDOS release key, so a new build installs over the old one and your data stays. Without them, CI falls back to a throwaway debug key, and you must uninstall before installing a newer build. Keep a private copy of the keystore: losing it means the next APK can't update the installed app.

## B. On a computer

Requirements: Flutter **3.32.8**, Android Studio (or the command-line SDK) with SDK 35, JDK 17, Python 3.

```bash
git clone https://github.com/<you>/EIDOS.git && cd EIDOS
flutter create --project-name eidos --org com.harrygeorge --platforms android .
python3 tool/configure_native.py android
flutter pub get
flutter run                      # on a connected phone or emulator
flutter test                     # shared unit tests
flutter test integration_test    # on-device tests (needs a device or emulator)
flutter build apk --release      # build/app/outputs/flutter-apk/app-release.apk
```

To build in your Supabase project, so you don't have to paste it in the app:

```bash
flutter build apk --release --dart-define=SUPABASE_URL=https://xxxx.supabase.co --dart-define=SUPABASE_ANON_KEY=eyJ...
```

`android/` is generated, not committed. Native changes go in `tool/configure_native.py`.

## C. Play Store release (when ready)

1. Create an upload key: `keytool -genkey -v -keystore upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload`.
2. Add it to the repo as GitHub secrets (base64 keystore, store password, key password, alias). Extend the Android job to write `android/key.properties`, and point `signingConfigs.release` at it in `configure_native.py`.
3. Build an App Bundle with `flutter build appbundle --release`, then upload it in the Play Console (one-time US$25 developer fee).

## Android specifics

* Minimum Android 7.0 (API 24), required by the link-opening plugin. Target SDK is Flutter's default (35).
* Permissions are asked when first used: microphone (Voice Studio, and speech recognition for spoken notes), camera (Visual Diary), notifications on Android 13+ (first reminder). Biometrics need no prompt.
* The manifest declares `<queries>` for the speech recognition service and for opening https links (Android 11 package visibility).
* `MainActivity` extends `FlutterFragmentActivity`, which biometric unlock needs.
* Reminders use inexact alarms (`inexactAllowWhileIdle`) and may arrive a few minutes late. No exact-alarm permission is needed.
* Some phones (Vivo, Xiaomi and others) stop background work aggressively. For reliable background sync, set EIDOS's battery setting to "No restrictions".
