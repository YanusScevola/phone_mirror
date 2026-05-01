import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:phone_mirror/features/mirror/presentation/phone_mirror_controller.dart';
import 'package:phone_mirror/features/mirror/presentation/phone_mirror_screen.dart';
import 'package:phone_mirror/features/runner/domain/connected_device.dart';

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

    test(
      'active mirror preview modes are tracked for rotation lock lifetime',
      () {
        const streaming = PhoneMirrorState(
          devicePreviewMode: DevicePreviewMode.streaming,
        );
        const fallback = PhoneMirrorState(
          devicePreviewMode: DevicePreviewMode.fallbackScreenshot,
        );
        const idle = PhoneMirrorState(
          devicePreviewMode: DevicePreviewMode.idle,
        );

        expect(streaming.isMirrorPreviewActive, isTrue);
        expect(fallback.isMirrorPreviewActive, isTrue);
        expect(idle.isMirrorPreviewActive, isFalse);
      },
    );

    test('manual rotation lock disables observed rotation sync', () {
      const automatic = PhoneMirrorState();
      const manual = PhoneMirrorState(manualRotationLockActive: true);

      expect(automatic.manualRotationLockActive, isFalse);
      expect(automatic.shouldSyncPreviewRotationFromDevice, isTrue);
      expect(manual.shouldSyncPreviewRotationFromDevice, isFalse);
    });

    test('display rotation preserves manual lock state', () {
      const state = PhoneMirrorState(manualRotationLockActive: true);

      final rotated = state.copyWithDisplayRotation(1);

      expect(rotated.rotationTurns, 0.25);
      expect(rotated.manualRotationLockActive, isTrue);
      expect(
        rotated
            .copyWith(manualRotationLockActive: false)
            .manualRotationLockActive,
        isFalse,
      );
    });

    test('active selected preview device preserves rotation override', () {
      const selectedDevice = ConnectedDevice(
        id: 'device-1',
        name: 'Pixel',
        status: DeviceConnectionStatus.available,
        transportId: 10,
      );
      const otherDevice = ConnectedDevice(
        id: 'device-2',
        name: 'Tablet',
        status: DeviceConnectionStatus.available,
        transportId: 20,
      );
      const state = PhoneMirrorState(
        devices: [selectedDevice, otherDevice],
        selectedDeviceId: 'device-1',
        devicePreviewMode: DevicePreviewMode.streaming,
      );

      expect(
        state.shouldPreservePreviewRotationOverride(
          selectedDevice.id,
          transportId: selectedDevice.transportId,
        ),
        isTrue,
      );
      expect(
        state.shouldPreservePreviewRotationOverride(
          selectedDevice.id,
          transportId: 99,
        ),
        isFalse,
      );
      expect(
        state.shouldPreservePreviewRotationOverride(
          otherDevice.id,
          transportId: otherDevice.transportId,
        ),
        isFalse,
      );
      expect(
        state
            .copyWith(devicePreviewMode: DevicePreviewMode.unavailable)
            .shouldPreservePreviewRotationOverride(
              selectedDevice.id,
              transportId: selectedDevice.transportId,
            ),
        isFalse,
      );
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

  group('Preview rotation animation', () {
    test('keeps right rotation direction across normalized wrap', () {
      expect(previewRotationAnimationDelta(0.75, 0), 0.25);
      expect(previewRotationAnimationDelta(1.0, 0.25), 0.25);
    });

    test('keeps left rotation direction across normalized wrap', () {
      expect(previewRotationAnimationDelta(0, 0.75), -0.25);
      expect(previewRotationAnimationDelta(1.0, 0.75), -0.25);
    });

    test('preserves normal quarter and half-turn deltas', () {
      expect(previewRotationAnimationDelta(0, 0.25), 0.25);
      expect(previewRotationAnimationDelta(0.25, 0), -0.25);
      expect(previewRotationAnimationDelta(0, 0.5), 0.5);
    });
  });

  group('Forced preview rotation sync', () {
    test('keeps target rotation when device reports old orientation', () {
      expect(
        previewRotationAfterForcedDeviceRequest(
          targetRotation: 1,
          observedRotation: 0,
        ),
        1,
      );
    });

    test('accepts observed rotation after it reaches the target', () {
      expect(
        previewRotationAfterForcedDeviceRequest(
          targetRotation: 5,
          observedRotation: 1,
        ),
        1,
      );
    });
  });
}
