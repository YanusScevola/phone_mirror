# Phone Mirror

Minimal desktop Flutter app for mirroring and controlling an Android device
through ADB.

The app opens directly into a phone preview with only `Left` and `Right`
rotation controls. It automatically picks the first available Android device,
starts a low-latency scrcpy-based preview when possible, and falls back to
`screenrecord` or periodic screenshots when the device encoder is not stable.

## Quick Start

1. Install Flutter and Android SDK Platform Tools.
2. Connect an Android phone with USB debugging enabled.
3. Check that ADB can see the device:

   ```sh
   adb devices -l
   ```

4. Install packages and run the desktop app:

   ```sh
   flutter pub get
   flutter run -d macos
   ```

Use `windows` or `linux` instead of `macos` on the corresponding desktop
platform.

## Guide

See [GUIDE.md](GUIDE.md) for setup, usage, troubleshooting, and development
notes.

## Checks

```sh
flutter analyze
flutter test
```
