# Phone Mirror Guide

## What This App Does

Phone Mirror is a desktop Flutter app for Android device mirroring. It uses ADB
to discover devices and starts a live preview using the bundled scrcpy server.
The app opens directly into a minimal phone preview with only two controls:
`Left` and `Right`. When low-latency preview is not available, it automatically
falls back to `screenrecord` and then to screenshot polling.

The current desktop targets are macOS, Windows, and Linux. macOS also includes a
native direct renderer inside the main preview.

## Requirements

- Flutter with Dart SDK compatible with `pubspec.yaml`.
- Android SDK Platform Tools, especially `adb`.
- An Android device or emulator with USB debugging enabled.
- macOS, Windows, or Linux desktop runtime.

ADB can be found through `ANDROID_HOME`, `ANDROID_SDK_ROOT`, or `PATH`. If the
app shows an ADB error, first verify the terminal can run:

```sh
adb devices -l
```

## Device Setup

1. On the Android device, enable Developer options.
2. Enable USB debugging.
3. Connect the device over USB.
4. Accept the RSA debugging prompt on the device.
5. Confirm the device is listed as `device`, not `unauthorized` or `offline`:

   ```sh
   adb devices -l
   ```

For emulators, start the emulator before launching Phone Mirror.

## Running Locally

Install dependencies:

```sh
flutter pub get
```

Run on macOS:

```sh
flutter run -d macos
```

Run on Windows:

```sh
flutter run -d windows
```

Run on Linux:

```sh
flutter run -d linux
```

## Using The App

1. Launch Phone Mirror.
2. Wait for the first available ADB device to be selected automatically.
3. Use `Left` and `Right` to rotate the phone preview.
4. Click, drag, scroll, and type into the preview to send input to the device.

Preview modes:

- `scrcpy-native/*`: low-latency native renderer, used on macOS.
- `scrcpy-player/*`: low-latency stream rendered through the Flutter player.
- `screenrecord`: ADB video fallback for devices with unstable scrcpy encoders.
- `screenshot`: final fallback based on repeated screenshots.

## Troubleshooting

### ADB unavailable

Make sure Platform Tools are installed and `adb` is available in `PATH`, or set
one of these environment variables:

```sh
export ANDROID_HOME="$HOME/Library/Android/sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export PATH="$ANDROID_HOME/platform-tools:$PATH"
```

On Windows, set the same variables in system environment settings and include
`%ANDROID_HOME%\platform-tools` in `Path`.

### Device is unauthorized

Disconnect and reconnect the USB cable, then accept the RSA debugging prompt on
the Android device. If the prompt does not appear, disable and re-enable USB
debugging.

### Device is offline

Restart ADB and reconnect the device:

```sh
adb kill-server
adb start-server
adb devices -l
```

### Preview does not start

Phone Mirror retries preview startup automatically. If the device encoder
crashes, it should switch to `screenrecord`; some corporate devices and old
Android builds restrict screen capture, so only screenshot fallback may work.

### Touch input is wrong after rotation

Use the rotate buttons until the visual orientation matches the phone. If input
still lands in the wrong place, disconnect and reconnect the device so the app
can re-read the device screen size.

## Development Notes

Important project paths:

- `lib/main.dart`: app bootstrap and theme.
- `lib/features/mirror/presentation/phone_mirror_screen.dart`: main UI.
- `lib/features/mirror/presentation/phone_mirror_controller.dart`: app state,
  automatic device selection, preview lifecycle, and input routing.
- `lib/features/runner/data/device_discovery.dart`: ADB device discovery.
- `lib/features/runner/data/device_preview_service.dart`: scrcpy,
  `screenrecord`, screenshot fallback, and input injection.
- `macos/Runner/MainFlutterWindow.swift`: macOS native renderer integration.
- `assets/third_party/scrcpy/`: bundled scrcpy server asset and notice.

Run checks before pushing:

```sh
flutter analyze
flutter test
```

Do not commit generated build output such as `build/`, `.dart_tool/`,
`macos/Flutter/ephemeral/`, or `macos/Pods/`.
