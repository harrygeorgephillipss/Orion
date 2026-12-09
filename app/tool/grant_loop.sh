#!/usr/bin/env bash
# Grants EPISTO's runtime permissions on the emulator as soon as the app is
# installed, so integration tests never stop at a system permission dialog.
# Runs in the background while `flutter test integration_test` installs and
# starts the app; gives up after five minutes.
for _ in $(seq 1 300); do
  if adb shell pm list packages 2>/dev/null | grep -q "package:app.episto$"; then
    adb shell pm grant app.episto android.permission.CAMERA 2>/dev/null
    adb shell pm grant app.episto android.permission.RECORD_AUDIO 2>/dev/null
    adb shell pm grant app.episto android.permission.POST_NOTIFICATIONS 2>/dev/null
  fi
  sleep 1
done
