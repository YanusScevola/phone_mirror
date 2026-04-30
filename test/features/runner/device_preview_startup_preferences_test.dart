import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:phone_mirror/features/runner/data/device_preview_service.dart';
import 'package:phone_mirror/features/runner/data/device_preview_startup_preferences.dart';

void main() {
  group('DevicePreviewStartupPreferences', () {
    test('round-trips profile and software encoder preference', () async {
      final directory = await Directory.systemTemp.createTemp(
        'preview_startup_preferences_',
      );
      addTearDown(() async {
        if (await directory.exists()) {
          await directory.delete(recursive: true);
        }
      });

      final store = DevicePreviewStartupPreferences.directory(directory);
      const preference = DevicePreviewStartupPreference(
        profile: DevicePreviewQualityProfile.fast,
        videoEncoder: ScrcpyEncoderRecoveryPlan.softwareAvcEncoder,
      );

      await store.write('usb:device/one', preference);
      final restored = await store.read('usb:device/one');

      expect(restored?.profile, DevicePreviewQualityProfile.fast);
      expect(
        restored?.videoEncoder,
        ScrcpyEncoderRecoveryPlan.softwareAvcEncoder,
      );
      expect(restored?.forceScreenrecord, isFalse);
    });

    test('round-trips screenrecord backend preference', () async {
      final directory = await Directory.systemTemp.createTemp(
        'preview_startup_preferences_',
      );
      addTearDown(() async {
        if (await directory.exists()) {
          await directory.delete(recursive: true);
        }
      });

      final store = DevicePreviewStartupPreferences.directory(directory);
      const preference = DevicePreviewStartupPreference(
        profile: DevicePreviewQualityProfile.ultraFast,
        forceScreenrecord: true,
      );

      await store.write('device:two', preference);
      final restored = await store.read('device:two');

      expect(restored?.profile, DevicePreviewQualityProfile.ultraFast);
      expect(restored?.videoEncoder, isNull);
      expect(restored?.forceScreenrecord, isTrue);
    });
  });
}
