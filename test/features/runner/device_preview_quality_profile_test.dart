import 'package:phone_mirror/features/runner/data/device_preview_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DevicePreviewQualityProfile', () {
    test('exposes expected low-latency presets', () {
      expect(DevicePreviewQualityProfile.ultraFast.maxSize, 360);
      expect(DevicePreviewQualityProfile.ultraFast.videoBitRate, 2000000);
      expect(DevicePreviewQualityProfile.ultraFast.maxFps, 60);
      expect(DevicePreviewQualityProfile.ultraFast.label, 'ultra');

      expect(DevicePreviewQualityProfile.fast.maxSize, 540);
      expect(DevicePreviewQualityProfile.fast.videoBitRate, 4000000);
      expect(DevicePreviewQualityProfile.fast.maxFps, 60);
      expect(DevicePreviewQualityProfile.fast.label, 'fast');

      expect(DevicePreviewQualityProfile.balanced.maxSize, 960);
      expect(DevicePreviewQualityProfile.balanced.videoBitRate, 12000000);
      expect(DevicePreviewQualityProfile.balanced.maxFps, 60);
      expect(DevicePreviewQualityProfile.balanced.label, 'balanced');

      expect(DevicePreviewQualityProfile.quality.maxFps, 60);
      expect(DevicePreviewQualityProfile.quality.maxSize, 1280);
      expect(DevicePreviewQualityProfile.quality.videoBitRate, 20000000);
      expect(DevicePreviewQualityProfile.quality.label, 'quality');
    });

    test('moves only toward lower-latency profiles', () {
      expect(
        DevicePreviewQualityProfile.quality.fasterProfile,
        DevicePreviewQualityProfile.balanced,
      );
      expect(
        DevicePreviewQualityProfile.balanced.fasterProfile,
        DevicePreviewQualityProfile.fast,
      );
      expect(
        DevicePreviewQualityProfile.fast.fasterProfile,
        DevicePreviewQualityProfile.ultraFast,
      );
      expect(DevicePreviewQualityProfile.ultraFast.fasterProfile, isNull);
    });
  });

  group('DevicePreviewService', () {
    test('detects native encoder stack corruption from scrcpy logs', () {
      const message = '''
[server] INFO: Device: [samsung] samsung SM-S911B (Android 13)
[server] DEBUG: Using video encoder: 'c2.qti.avc.encoder'
stack corruption detected (-fstack-protector)
Aborted
''';

      expect(DevicePreviewService.isScrcpyEncoderCrash(message), isTrue);
    });
  });
}
