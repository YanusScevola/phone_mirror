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

  group('DeviceUserRotationSetting', () {
    test('parses locked user rotation output', () {
      final setting = DeviceUserRotationSetting.parse('lock 3\n');

      expect(setting.mode, DeviceUserRotationMode.locked);
      expect(setting.rotation, 3);
      expect(setting.toAdbUserRotationArgs(), ['lock', '3']);
    });

    test('parses free user rotation output', () {
      final setting = DeviceUserRotationSetting.parse('free\n');

      expect(setting.mode, DeviceUserRotationMode.free);
      expect(setting.rotation, isNull);
      expect(setting.toAdbUserRotationArgs(), ['free']);
    });

    test('normalizes preview turns to Android rotation values', () {
      expect(DeviceUserRotationSetting.normalizeRotation(0), 0);
      expect(DeviceUserRotationSetting.normalizeRotation(0.25), 1);
      expect(DeviceUserRotationSetting.normalizeRotation(0.5), 2);
      expect(DeviceUserRotationSetting.normalizeRotation(0.75), 3);
      expect(DeviceUserRotationSetting.normalizeRotation(-0.25), 3);
      expect(DeviceUserRotationSetting.normalizeRotation(1.25), 1);
    });
  });

  group('DeviceFixedToUserRotationSetting', () {
    test('parses enabled fixed rotation output', () {
      final setting = DeviceFixedToUserRotationSetting.parse('enabled\n');

      expect(setting.mode, DeviceFixedToUserRotationMode.enabled);
      expect(setting.toAdbFixedToUserRotationArg(), 'enabled');
    });

    test('parses default fixed rotation output', () {
      final setting = DeviceFixedToUserRotationSetting.parse('default\n');

      expect(setting.mode, DeviceFixedToUserRotationMode.systemDefault);
      expect(setting.toAdbFixedToUserRotationArg(), 'default');
    });
  });

  group('ScrcpyEncoderRecoveryPlan', () {
    test('lowers profile before changing encoder', () {
      const plan = ScrcpyEncoderRecoveryPlan();

      final action = plan.next(
        currentProfile: DevicePreviewQualityProfile.quality,
        softwareEncoderPreferred: false,
      );

      expect(action.kind, ScrcpyEncoderRecoveryKind.lowerProfile);
      expect(action.profile, DevicePreviewQualityProfile.balanced);
      expect(action.videoEncoder, isNull);
    });

    test('keeps software encoder while lowering profile', () {
      const plan = ScrcpyEncoderRecoveryPlan();

      final action = plan.next(
        currentProfile: DevicePreviewQualityProfile.fast,
        softwareEncoderPreferred: true,
      );

      expect(action.kind, ScrcpyEncoderRecoveryKind.lowerProfile);
      expect(action.profile, DevicePreviewQualityProfile.ultraFast);
      expect(action.videoEncoder, ScrcpyEncoderRecoveryPlan.softwareAvcEncoder);
    });

    test('switches to software encoder after reaching lowest profile', () {
      const plan = ScrcpyEncoderRecoveryPlan();

      final action = plan.next(
        currentProfile: DevicePreviewQualityProfile.ultraFast,
        softwareEncoderPreferred: false,
      );

      expect(action.kind, ScrcpyEncoderRecoveryKind.softwareEncoder);
      expect(action.profile, DevicePreviewQualityProfile.ultraFast);
      expect(action.videoEncoder, ScrcpyEncoderRecoveryPlan.softwareAvcEncoder);
    });

    test('falls back to screenrecord after software encoder also fails', () {
      const plan = ScrcpyEncoderRecoveryPlan();

      final action = plan.next(
        currentProfile: DevicePreviewQualityProfile.ultraFast,
        softwareEncoderPreferred: true,
      );

      expect(action.kind, ScrcpyEncoderRecoveryKind.screenrecordFallback);
      expect(action.profile, DevicePreviewQualityProfile.ultraFast);
      expect(action.videoEncoder, isNull);
    });
  });
}
