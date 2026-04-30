import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:phone_mirror/features/mirror/presentation/phone_mirror_controller.dart';

void main() {
  group('PhoneMirrorState rotation metadata', () {
    test('quarter turn preserves stream fields and swaps video axes', () {
      const state = PhoneMirrorState(
        selectedDeviceId: 'device-1',
        devicePreviewMode: DevicePreviewMode.streaming,
        devicePreviewStreamUrl: 'http://127.0.0.1:12345/preview.h264',
        devicePreviewNativeHost: '127.0.0.1',
        devicePreviewNativePort: 12345,
        devicePreviewBackendName: 'scrcpy-native/quality',
        devicePreviewVideoWidth: 720,
        devicePreviewVideoHeight: 1280,
      );

      final rotated = state.copyWithDisplayRotation(1);

      expect(rotated.devicePreviewMode, DevicePreviewMode.streaming);
      expect(rotated.devicePreviewStreamUrl, state.devicePreviewStreamUrl);
      expect(rotated.devicePreviewNativeHost, state.devicePreviewNativeHost);
      expect(rotated.devicePreviewNativePort, state.devicePreviewNativePort);
      expect(rotated.devicePreviewBackendName, state.devicePreviewBackendName);
      expect(rotated.rotationTurns, 0.25);
      expect(rotated.devicePreviewVideoWidth, 1280);
      expect(rotated.devicePreviewVideoHeight, 720);
    });

    test('half turn preserves video axes', () {
      const state = PhoneMirrorState(
        devicePreviewMode: DevicePreviewMode.streaming,
        devicePreviewVideoWidth: 720,
        devicePreviewVideoHeight: 1280,
      );

      final rotated = state.copyWithDisplayRotation(2);

      expect(rotated.rotationTurns, 0.5);
      expect(rotated.devicePreviewVideoWidth, 720);
      expect(rotated.devicePreviewVideoHeight, 1280);
    });

    test('axis swap detection only changes across portrait and landscape', () {
      const portrait = PhoneMirrorState(rotationTurns: 0);
      const landscape = PhoneMirrorState(rotationTurns: 0.25);

      expect(portrait.swapsPreviewAxesForDisplayRotation(1), isTrue);
      expect(portrait.swapsPreviewAxesForDisplayRotation(2), isFalse);
      expect(landscape.swapsPreviewAxesForDisplayRotation(0), isTrue);
      expect(landscape.swapsPreviewAxesForDisplayRotation(3), isFalse);
    });
  });

  group('PhoneMirrorState startup bridge frame', () {
    test(
      'is active while startup or live preview is waiting for first frame',
      () {
        final frame = Uint8List.fromList(const [1, 2, 3]);

        expect(
          PhoneMirrorState(
            devicePreviewMode: DevicePreviewMode.starting,
            selectedDevicePreviewBytes: frame,
          ).hasStartupBridgeFrame,
          isTrue,
        );
        expect(
          PhoneMirrorState(
            devicePreviewMode: DevicePreviewMode.streaming,
            selectedDevicePreviewBytes: frame,
          ).hasStartupBridgeFrame,
          isTrue,
        );
      },
    );

    test('is inactive outside startup/live preview states', () {
      final frame = Uint8List.fromList(const [1, 2, 3]);

      expect(
        PhoneMirrorState(
          devicePreviewMode: DevicePreviewMode.fallbackScreenshot,
          selectedDevicePreviewBytes: frame,
        ).hasStartupBridgeFrame,
        isFalse,
      );
      expect(
        PhoneMirrorState(
          devicePreviewMode: DevicePreviewMode.unavailable,
          selectedDevicePreviewBytes: frame,
        ).hasStartupBridgeFrame,
        isFalse,
      );
    });
  });
}
