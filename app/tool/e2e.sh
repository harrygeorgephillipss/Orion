#!/usr/bin/env bash
# End-to-end check of the signed release APK on a running emulator, driven
# the way a person would use it: install, watch the intro, set up on this
# phone, chat, then close and reopen the app to check that everything was
# kept. Screenshots are printed as "EPISTO-SHOT <name> <base64>" lines.
#
#   tool/e2e.sh delivered.apk e2e.apk
#
# delivered.apk is the build people install: it is installed, updated in
# place and opened, and the intro is captured. e2e.apk is the same code built
# with EPISTO_E2E, which writes the screen's labels and their positions to
# the log (lib/core/e2e_probe.dart), so tool/drive.py can find buttons and
# fields by label; it is used for everything after the intro: setting up,
# chatting, a sticker, Settings, turning on the app lock, and reopening
# EPISTO, which must ask for the PIN and still have everything.
#
# Exits non-zero when the app crashes or any step fails (each failure is
# printed as an "E2E-FAIL" line); the remaining steps still run.
set -u
APK="$1"
E2E="$2"
PKG=app.episto
fails=0
step() {
  if ! "$@"; then
    echo "E2E-FAIL: $*"
    fails=$((fails + 1))
  fi
}
drive() { python3 tool/drive.py "$@"; }
# A screenshot, printed straight away so it is in the log even if a later step fails.
cap() {
  adb exec-out screencap -p > "$1.png" && echo "EPISTO-SHOT $1 $(base64 -w0 "$1.png")"
}
LOGCAT_PID=""
# The device log streams into a file on this machine, so the lines from just
# before a failure survive even if the emulator itself goes away.
start_log() {
  [ -n "$LOGCAT_PID" ] && kill "$LOGCAT_PID" 2> /dev/null
  adb logcat -v time > "device-log-$1.txt" 2>&1 &
  LOGCAT_PID=$!
  LOGFILE="device-log-$1.txt"
}
lost() {
  echo "E2E-FAIL: the emulator disconnected ($1)"
  echo "--- last device log lines before it went away ---"
  grep -E "flutter|EPISTO|AndroidRuntime|DEBUG|libc|vulkan|gfxstream|lowmemorykiller|ActivityManager: (Killing|Process)" "$LOGFILE" | tail -60
  echo "--- this machine's memory ---"
  free -m
  sudo dmesg 2> /dev/null | grep -iE "out of memory|killed process|oom" | tail -5
  exit 3
}
alive() {
  if ! adb get-state > /dev/null 2>&1; then
    lost "$1"
  fi
  if ! adb shell pidof "$PKG" > /dev/null; then
    echo "E2E-FAIL: EPISTO stopped ($1)"
    adb logcat -d -t 400 | grep -E "AndroidRuntime|flutter|EPISTO|DEBUG" | tail -120
    fails=$((fails + 1))
    return 1
  fi
}

adb install "$APK" || { echo "E2E-FAIL: install"; exit 1; }
# A newer build must install over an older one signed with the same key.
adb install -r "$APK" || { echo "E2E-FAIL: update install"; exit 1; }
adb shell settings put global transition_animation_scale 1
adb shell settings put global window_animation_scale 1
adb shell settings put global animator_duration_scale 1
adb logcat -c
start_log release

# 1. First launch of the delivered build: the animated intro, every 0.4 s.
adb shell am start -n "$PKG/.MainActivity"
for i in $(seq -w 1 16); do
  adb exec-out screencap -p > "intro-$i.png"
  sleep 0.4
done
for f in intro-*.png; do
  echo "EPISTO-SHOT ${f%.png} $(base64 -w0 "$f")"
done
alive "after launch" || exit 1
# The pages move on by themselves every 5.6 s: page 2, page 3, then page 1.
for n in 1 2 3 4 5 6 7; do
  sleep 2
  cap "intro-later-$n"
  alive "during the intro" || exit 1
done
grep -m1 -iE "rendering backend|Impeller|Skia" "$LOGFILE" || true
adb uninstall "$PKG" > /dev/null

# The same code with labels exposed, for the steps that need taps. The
# driver reads the screen through uiautomator, which needs a screen that
# settles, so animations are off from here (the intro shows its final state).
adb shell settings put global transition_animation_scale 0
adb shell settings put global window_animation_scale 0
adb shell settings put global animator_duration_scale 0
adb install "$E2E" || { echo "E2E-FAIL: install the e2e build"; exit 1; }
# Android's own permission dialogs are outside EPISTO, where the driver can't
# read labels: grant what EPISTO asks for up front (the integration tests do
# the same through tool/grant_loop.sh).
for perm in POST_NOTIFICATIONS CAMERA RECORD_AUDIO; do
  adb shell pm grant "$PKG" "android.permission.$perm" || true
done
adb logcat -c
start_log e2e
adb shell am start -n "$PKG/.MainActivity"
sleep 3

# 2. Set up on this phone.
step drive tap "Get started" 20
drive shot setup
step drive field 0 "Harry"
step drive field 1 "harry"
drive hidekb
step drive tap "Continue"
sleep 1
step drive wait "Chats" 20
alive "after setup"
drive shot chats

# 3. A conversation: send a message, see the reply arrive.
step drive tapuntil "Meera Pillai" "Attach"
step drive wait "Sending the photos tonight"
drive shot conversation
step drive field 0 "Hello from the emulator"
step drive tap "Send"
sleep 6
alive "after sending"
drive shot conversation-reply
step drive wait "Hello from the emulator" 5

# 3b. A sticker from EPISTO's own set, through the sticker tray.
drive hidekb
step drive tap "Stickers"
step drive tap "EPISTO stickers"
drive shot sticker-tray
step drive tap "Send Haha sticker"
sleep 5
drive shot sticker-sent
step drive tap "Keyboard"
drive hidekb

# 4. The attachment menu, then back to Chats with the screen's own Back
# button (closing the menu gives the message box its focus back, so the
# phone's Back key would only bring the keyboard up again).
drive hidekb
step drive tap "Attach"
step drive wait "Take a photo" 8
drive shot attach-menu
drive back
sleep 1
drive hidekb
step drive tapuntil "Back" "Chats"

# 5. Settings: permissions and storage.
step drive tapuntil "Profile" "Edit profile"
step drive tapuntil "Settings" "Profile visible to"
drive shot settings
step drive scrollto "Permissions"
step drive tapuntil "Permissions" "asks only at the moment"
drive shot permissions
drive back
step drive scrollto "Storage"
step drive tapuntil "Storage" "used by EPISTO on this phone"
drive shot storage
drive back

# 5b. App lock: EPISTO's own PIN (2580), separate from the phone's.
step drive scrollto "App lock"
step drive tapuntil "App lock" "Turn on app lock"
step drive tapuntil "Turn on app lock" "Choose a PIN for EPISTO"
for d in 2 5 8 0; do step drive tap "$d" 8; done
step drive tap "Next"
for d in 2 5 8 0; do step drive tap "$d" 8; done
step drive wait "Change PIN" 20
drive shot app-lock-on
drive back
drive back

# 5c. A chat wallpaper: Settings → Chat wallpaper → Dusk, then Chats and a
# chat with it behind them.
step drive tapuntil "Settings" "Profile visible to"
step drive scrollto "Chat wallpaper"
step drive tapuntil "Chat wallpaper" "Your photo"
step drive tap "Dusk"
sleep 1
drive shot wallpaper-chooser
drive back
drive back
step drive tapuntil "Chats" "Night Readers"
drive shot wallpaper-chats

# 5d. Swipes, each caught half way: from Chats to Stories and back, a
# message swiped to reply, and a swipe back out of the chat.
step drive swipe "Night Readers" -0.55 swipe-tabs-half
step drive wait "Add to your Story" 10
drive shot swipe-tabs-stories
step drive swipe "Add to your Story" 0.55
step drive wait "Night Readers" 10
step drive tapuntil "Meera Pillai" "Attach"
# The newest message from Meera (older ones may be under the header by
# now), from its left part: her messages sit on the left.
step drive swipefrom "Ha, yes" 0.15 0.45 swipe-reply-half
step drive wait "Replying to" 10
drive shot swipe-reply
step drive tap "Cancel reply"
drive hidekb
# From the header (no message there to reply to).
step drive swipeat 0.3 0.10 0.55 swipe-back-half
step drive wait "Night Readers" 10
drive shot swipe-back-done

# 6. Close EPISTO completely and open it again: it opens locked, the PIN
# opens it, and everything is still there.
adb shell am force-stop "$PKG"
sleep 1
adb shell am start -n "$PKG/.MainActivity"
sleep 4
alive "after restart"
step drive wait "Enter your EPISTO PIN" 15
drive shot lock-screen
for d in 2 5 8 0; do step drive tap "$d" 8; done
step drive wait "Chats" 20
step drive tapuntil "Meera Pillai" "Attach"
step drive wait "Hello from the emulator" 10
drive shot after-restart

echo "--- EPISTO log lines ---"
adb logcat -d | grep -E "EPISTO|AndroidRuntime" | tail -80
kill "$LOGCAT_PID" 2> /dev/null
echo "E2E finished with $fails failed step(s)."
exit "$fails"
