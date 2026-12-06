# Building EIDOS for iOS

iOS apps can only be compiled on **macOS with Xcode**. Putting EIDOS on a real iPhone also needs **Apple code signing**. There are three routes.

## A. What CI already does (no Mac needed)

On every push, the **iOS** job runs on GitHub's macOS machines (Xcode 16.4). It:

* compiles EIDOS for iPhone in release mode, without signing, and attaches `eidos-ios-unsigned.ipa`;
* boots an iPhone simulator and runs the integration tests there.

The unsigned IPA proves the code builds for iOS. It **cannot be installed on an iPhone as-is**: iOS refuses unsigned apps.

## B. Installing on a real iPhone

Pick one:

1. **Apple Developer Program (US$99 a year), no Mac.** Add your signing certificate and provisioning profile to GitHub secrets, or use a hosted Flutter CI such as Codemagic, which manages signing. Then build a signed IPA and send it to your iPhone through **TestFlight**. This is also the only route that allows **remote push notifications** (APNs).
2. **A Mac and a free Apple ID.** Open `ios/Runner.xcworkspace` in Xcode, choose your Apple ID under *Signing & Capabilities*, plug in the iPhone and press Run. The app expires after 7 days and must be reinstalled.
3. **A friend's Mac.** Route 2 on borrowed hardware: about 20 minutes once Xcode is installed.

## C. On a Mac (development)

Requirements: macOS 14+, Xcode 16.4, CocoaPods, Flutter **3.32.8**, Python 3.

```bash
git clone https://github.com/<you>/EIDOS.git && cd EIDOS
flutter create --project-name eidos --org com.harrygeorge --platforms ios .
python3 tool/configure_native.py ios
flutter pub get
flutter build ios --config-only --no-codesign
python3 tool/configure_native.py ios      # second pass patches the generated Podfile
open ios/Runner.xcworkspace               # set your Team under Signing & Capabilities
flutter run                               # on a simulator or a plugged-in iPhone
flutter test integration_test -d <simulator-or-device-id>
```

Release for TestFlight:

```bash
flutter build ipa --release --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
# then upload build/ios/ipa/*.ipa with Xcode Organizer or Transporter
```

`ios/` is generated, not committed. Native changes go in `tool/configure_native.py`.

## iOS specifics

* Minimum iOS 14.0.
* Usage descriptions are set for microphone, camera, photo library and Face ID. iOS asks the first time each is used.
* Secrets use the Keychain with `first_unlock_this_device`, so background sync can read them after the first unlock and they never go to iCloud backups.
* Background sync uses Background App Refresh. iOS decides when it runs, sometimes rarely, and never after the app is force-quit. Opening EIDOS always syncs.
* Reminders are local notifications and need no Apple account. Remote push needs the Developer Program (route B1).
* Videos recorded on iPhone may be HEVC (.mov). Most Android phones from the last several years play HEVC. Very old ones may not.
