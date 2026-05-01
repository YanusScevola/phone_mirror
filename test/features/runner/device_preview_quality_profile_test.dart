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

  group('DevicePreviewDisplayRotation', () {
    test('normalizes preview turns to display rotation values', () {
      expect(DevicePreviewDisplayRotation.fromTurns(0), 0);
      expect(DevicePreviewDisplayRotation.fromTurns(0.25), 1);
      expect(DevicePreviewDisplayRotation.fromTurns(0.5), 2);
      expect(DevicePreviewDisplayRotation.fromTurns(0.75), 3);
      expect(DevicePreviewDisplayRotation.fromTurns(-0.25), 3);
      expect(DevicePreviewDisplayRotation.fromTurns(1.25), 1);
    });

    test('maps preview button deltas to scrcpy rotate-device steps', () {
      expect(DevicePreviewDisplayRotation.scrcpyRotateStepsForDelta(0.25), 1);
      expect(DevicePreviewDisplayRotation.scrcpyRotateStepsForDelta(-0.25), 3);
    });

    test('maps display rotation values to preview turns', () {
      expect(DevicePreviewDisplayRotation.turnsFromRotation(0), 0);
      expect(DevicePreviewDisplayRotation.turnsFromRotation(1), 0.25);
      expect(DevicePreviewDisplayRotation.turnsFromRotation(2), 0.5);
      expect(DevicePreviewDisplayRotation.turnsFromRotation(3), 0.75);
      expect(DevicePreviewDisplayRotation.turnsFromRotation(-1), 0.75);
      expect(DevicePreviewDisplayRotation.turnsFromRotation(5), 0.25);
    });
  });

  group('DeviceDisplayRotation', () {
    test('parses internal viewport orientation from dumpsys display', () {
      const output = '''
DISPLAY MANAGER (dumpsys display)
  mViewports=[DisplayViewport{type=INTERNAL, valid=true, orientation=3, logicalFrame=Rect(0, 0 - 2340, 1080)}]
''';

      expect(DeviceDisplayRotation.fromDumpsysDisplay(output), 3);
    });

    test('parses display device rotation fallback from dumpsys display', () {
      const output = '''
DisplayDeviceInfo{"Built-in Screen": uniqueId="local:1", 1080 x 2340, rotation 1, type INTERNAL, state ON}
''';

      expect(DeviceDisplayRotation.fromDumpsysDisplay(output), 1);
    });

    test('parses window display rotation fallback', () {
      const output = '''
mGlobalConfiguration={1.0 winConfig={ mDisplayRotation=ROTATION_2 mRotation=ROTATION_2 }}
''';

      expect(DeviceDisplayRotation.fromDumpsysWindow(output), 2);
    });

    test('returns null when dumpsys output has no rotation', () {
      expect(DeviceDisplayRotation.fromDumpsysDisplay('no rotation'), isNull);
      expect(DeviceDisplayRotation.fromDumpsysWindow('no rotation'), isNull);
    });
  });

  group('DeviceRotationWindowManagerCommands', () {
    test('rotation request forces WindowManager orientation override', () {
      final commands =
          DeviceRotationWindowManagerCommands.requestUserRotationOverride(5);

      expect(commands, [
        ['shell', 'settings', 'put', 'system', 'accelerometer_rotation', '0'],
        ['shell', 'settings', 'put', 'system', 'user_rotation', '1'],
        ['shell', 'wm', 'user-rotation', 'lock', '1'],
        ['shell', 'wm', 'fixed-to-user-rotation', 'enabled'],
        ['shell', 'wm', 'set-ignore-orientation-request', 'true'],
      ]);
      expect(
        DeviceRotationWindowManagerCommands.requestUserRotationOverride(-1),
        [
          ['shell', 'settings', 'put', 'system', 'accelerometer_rotation', '0'],
          ['shell', 'settings', 'put', 'system', 'user_rotation', '3'],
          ['shell', 'wm', 'user-rotation', 'lock', '3'],
          ['shell', 'wm', 'fixed-to-user-rotation', 'enabled'],
          ['shell', 'wm', 'set-ignore-orientation-request', 'true'],
        ],
      );
    });

    test('builds safe release commands for WindowManager blockers', () {
      final commands =
          DeviceRotationWindowManagerCommands.safeReleaseRotationRequest();
      final flatCommands = commands.expand((command) => command);

      expect(commands, [
        ['shell', 'wm', 'user-rotation', 'free'],
        ['shell', 'wm', 'fixed-to-user-rotation', 'default'],
        ['shell', 'wm', 'set-ignore-orientation-request', 'false'],
      ]);
      expect(flatCommands, isNot(contains('enabled')));
      expect(flatCommands, isNot(contains('disabled')));
    });

    test('builds exact restore commands from captured rotation state', () {
      final commands =
          DeviceRotationWindowManagerCommands.restoreRotationRequest(
            userRotation: const DeviceUserRotationSetting.locked(3),
            fixedToUserRotation:
                const DeviceFixedToUserRotationSetting.enabledIfNoAutoRotation(),
            ignoreOrientationRequest: true,
            systemUserRotation: 2,
            accelerometerRotation: false,
          );

      expect(commands, [
        ['shell', 'wm', 'user-rotation', 'lock', '3'],
        [
          'shell',
          'wm',
          'fixed-to-user-rotation',
          'enabled_if_no_auto_rotation',
        ],
        ['shell', 'wm', 'set-ignore-orientation-request', 'true'],
        ['shell', 'settings', 'put', 'system', 'user_rotation', '2'],
        ['shell', 'settings', 'put', 'system', 'accelerometer_rotation', '0'],
      ]);
    });

    test('builds guarded device-side release lease command', () {
      final command =
          DeviceRotationWindowManagerCommands.renewRotationReleaseLease(
            token: 'lease-token-1',
            ttl: DevicePreviewService.rotationReleaseLeaseTtl,
            restoreUserRotation: const DeviceUserRotationSetting.locked(2),
            restoreFixedToUserRotation:
                const DeviceFixedToUserRotationSetting.enabledIfNoAutoRotation(),
            restoreIgnoreOrientationRequest: true,
            restoreAccelerometerRotation: false,
            restoreSystemUserRotation: 3,
            restartWatchdog: true,
          );
      final script = command[3];

      expect(command.take(3), ['shell', 'sh', '-c']);
      expect(script, contains("token='lease-token-1'"));
      expect(script, contains('ttl=5'));
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands.rotationReleaseLeaseTokenPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands.rotationReleaseLeaseDeadlinePath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands
              .rotationReleaseLeaseWatchdogPidPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands
              .rotationReleaseAccelerometerRotationPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands
              .rotationReleaseSystemUserRotationPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands.rotationReleaseUserRotationPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands
              .rotationReleaseFixedToUserRotationPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands
              .rotationReleaseIgnoreOrientationRequestPath,
        ),
      );
      expect(script, contains('write_file() {'));
      expect(script, contains('write_file "\$token_file" "\$token"'));
      expect(script, contains('write_file "\$deadline_file" "\$deadline"'));
      expect(script, contains('write_file "\$pid_file" "\$token \$!"'));
      expect(script, contains('write_file "\$user_rotation_file" \'lock 2\''));
      expect(
        script,
        contains(
          'write_file "\$fixed_to_user_rotation_file" '
          '\'enabled_if_no_auto_rotation\'',
        ),
      );
      expect(
        script,
        contains('write_file "\$ignore_orientation_request_file" \'true\''),
      );
      expect(script, contains('write_file "\$accelerometer_file" \'0\''));
      expect(
        script,
        contains('write_file "\$system_user_rotation_file" \'3\''),
      );
      expect(script, isNot(contains('> "\$token_file"')));
      expect(script, isNot(contains('> "\$deadline_file"')));
      expect(script, contains('trap "" HUP'));
      expect(script, contains('expected_token="\$1"'));
      expect(script, contains('restart_watchdog=1'));
      expect(script, contains('now=\$(date +%s 2>/dev/null)'));
      expect(script, contains('deadline=\$((now + ttl))'));
      expect(script, contains('kill -0 "\$pid"'));
      expect(script, contains('pid_token=\${pid_entry%% *}'));
      expect(script, contains('kill "\$pid" 2>/dev/null || true'));
      expect(script, contains('nohup sh -c'));
      expect(
        script,
        contains('[ "\$current" = "\$expected_token" ] || exit 0'),
      );
      expect(script, contains('if [ "\$now" -ge "\$deadline" ]; then'));
      expect(script, contains('wm user-rotation free || true'));
      expect(script, contains('wm user-rotation lock "\$restore_user_value"'));
      expect(
        script,
        contains(
          'wm fixed-to-user-rotation '
          '"\$restore_fixed_to_user_rotation"',
        ),
      );
      expect(script, contains('wm fixed-to-user-rotation default || true'));
      expect(
        script,
        contains(
          'wm set-ignore-orientation-request '
          '"\$restore_ignore_orientation_request"',
        ),
      );
      expect(script, contains('wm set-ignore-orientation-request false'));
      expect(
        script,
        contains('settings put system user_rotation "\$restore_user_rotation"'),
      );
      expect(script, contains('settings put system user_rotation 0 || true'));
      expect(
        script,
        contains(
          'settings put system accelerometer_rotation '
          '"\$restore_accelerometer"',
        ),
      );
      expect(
        script,
        contains('settings put system accelerometer_rotation 1 || true'),
      );
      expect(
        script,
        contains(
          'rm -f "\$token_file" "\$deadline_file" "\$pid_file" '
          '"\$accelerometer_file" "\$system_user_rotation_file" '
          '"\$user_rotation_file" "\$fixed_to_user_rotation_file" '
          '"\$ignore_orientation_request_file"',
        ),
      );
    });

    test('builds foreground release guard command', () {
      final command =
          DeviceRotationWindowManagerCommands.startRotationReleaseGuard(
            token: 'guard-token-1',
          );
      final script = command[3];

      expect(command.take(3), ['shell', 'sh', '-c']);
      expect(script, contains("token='guard-token-1'"));
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands.rotationReleaseLeaseTokenPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands.rotationReleaseLeaseDeadlinePath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands
              .rotationReleaseLeaseWatchdogPidPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands
              .rotationReleaseAccelerometerRotationPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands
              .rotationReleaseSystemUserRotationPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands.rotationReleaseUserRotationPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands
              .rotationReleaseFixedToUserRotationPath,
        ),
      );
      expect(
        script,
        contains(
          DeviceRotationWindowManagerCommands
              .rotationReleaseIgnoreOrientationRequestPath,
        ),
      );
      expect(script, contains('trap release_rotation HUP INT TERM EXIT'));
      expect(script, contains('wm user-rotation free || true'));
      expect(script, contains('wm user-rotation lock "\$restore_user_value"'));
      expect(script, contains('wm fixed-to-user-rotation default || true'));
      expect(script, contains('wm set-ignore-orientation-request false'));
      expect(
        script,
        contains('settings put system user_rotation "\$restore_user_rotation"'),
      );
      expect(script, contains('settings put system user_rotation 0 || true'));
      expect(
        script,
        contains(
          'settings put system accelerometer_rotation '
          '"\$restore_accelerometer"',
        ),
      );
      expect(script, contains('write_file() {'));
      expect(script, contains('write_file "\$token_file" "\$token"'));
      expect(script, isNot(contains('> "\$token_file"')));
      expect(script, contains('if [ "\$current" = "\$token" ]; then'));
      expect(
        script,
        contains(
          'rm -f "\$token_file" "\$deadline_file" "\$pid_file" '
          '"\$accelerometer_file" "\$system_user_rotation_file" '
          '"\$user_rotation_file" "\$fixed_to_user_rotation_file" '
          '"\$ignore_orientation_request_file"',
        ),
      );
      expect(script, contains('[ "\$current" = "\$token" ] || exit 0'));
      expect(script, isNot(contains('nohup')));
    });

    test('builds lease clear command', () {
      expect(DeviceRotationWindowManagerCommands.clearRotationReleaseLease(), [
        'shell',
        'rm',
        '-f',
        DeviceRotationWindowManagerCommands.rotationReleaseLeaseTokenPath,
        DeviceRotationWindowManagerCommands.rotationReleaseLeaseDeadlinePath,
        DeviceRotationWindowManagerCommands.rotationReleaseLeaseWatchdogPidPath,
        DeviceRotationWindowManagerCommands
            .rotationReleaseAccelerometerRotationPath,
        DeviceRotationWindowManagerCommands
            .rotationReleaseSystemUserRotationPath,
        DeviceRotationWindowManagerCommands.rotationReleaseUserRotationPath,
        DeviceRotationWindowManagerCommands
            .rotationReleaseFixedToUserRotationPath,
        DeviceRotationWindowManagerCommands
            .rotationReleaseIgnoreOrientationRequestPath,
      ]);
    });
  });

  group('DeviceUserRotationSetting', () {
    test('parses adb user-rotation output', () {
      final free = DeviceUserRotationSetting.parse('free\n');
      expect(free.mode, DeviceUserRotationMode.free);
      expect(free.rotation, isNull);

      final locked = DeviceUserRotationSetting.parse('lock 3\n');
      expect(locked.mode, DeviceUserRotationMode.locked);
      expect(locked.rotation, 3);

      final lockedAlias = DeviceUserRotationSetting.parse('locked 1\n');
      expect(lockedAlias.mode, DeviceUserRotationMode.locked);
      expect(lockedAlias.rotation, 1);
    });

    test('builds adb user-rotation restore args', () {
      expect(const DeviceUserRotationSetting.free().toAdbUserRotationArgs(), [
        'free',
      ]);
      expect(
        const DeviceUserRotationSetting.locked(2).toAdbUserRotationArgs(),
        ['lock', '2'],
      );
    });
  });

  group('DeviceFixedToUserRotationSetting', () {
    test('parses adb fixed-to-user-rotation output', () {
      expect(
        DeviceFixedToUserRotationSetting.parse('enabled\n').mode,
        DeviceFixedToUserRotationMode.enabled,
      );
      expect(
        DeviceFixedToUserRotationSetting.parse('disabled\n').mode,
        DeviceFixedToUserRotationMode.disabled,
      );
      expect(
        DeviceFixedToUserRotationSetting.parse('default\n').mode,
        DeviceFixedToUserRotationMode.systemDefault,
      );
      expect(
        DeviceFixedToUserRotationSetting.parse(
          'enabled_if_no_auto_rotation\n',
        ).mode,
        DeviceFixedToUserRotationMode.enabledIfNoAutoRotation,
      );
    });

    test('builds adb fixed-to-user-rotation restore args', () {
      expect(
        const DeviceFixedToUserRotationSetting.enabled()
            .toAdbFixedToUserRotationArg(),
        'enabled',
      );
      expect(
        const DeviceFixedToUserRotationSetting.disabled()
            .toAdbFixedToUserRotationArg(),
        'disabled',
      );
      expect(
        const DeviceFixedToUserRotationSetting.systemDefault()
            .toAdbFixedToUserRotationArg(),
        'default',
      );
      expect(
        const DeviceFixedToUserRotationSetting.enabledIfNoAutoRotation()
            .toAdbFixedToUserRotationArg(),
        'enabled_if_no_auto_rotation',
      );
    });
  });

  group('DeviceIgnoreOrientationRequestSetting', () {
    test('parses adb ignore-orientation-request output', () {
      expect(
        DeviceIgnoreOrientationRequestSetting.parse(
          'ignoreOrientationRequest true for displayId=0\n',
        ),
        isTrue,
      );
      expect(DeviceIgnoreOrientationRequestSetting.parse('false\n'), isFalse);
      expect(DeviceIgnoreOrientationRequestSetting.parse('1\n'), isTrue);
      expect(DeviceIgnoreOrientationRequestSetting.parse('0\n'), isFalse);
      expect(
        DeviceIgnoreOrientationRequestSetting.parse(
          'displayId=0 ignoreOrientationRequest true\n',
        ),
        isTrue,
      );
    });
  });

  group('DeviceSystemRotationSettings', () {
    test('parses accelerometer_rotation output', () {
      expect(
        DeviceSystemRotationSettings.parseAccelerometerRotation('1\n'),
        isTrue,
      );
      expect(
        DeviceSystemRotationSettings.parseAccelerometerRotation('0\n'),
        isFalse,
      );
      expect(
        DeviceSystemRotationSettings.parseAccelerometerRotation('true\n'),
        isTrue,
      );
      expect(
        DeviceSystemRotationSettings.parseAccelerometerRotation('false\n'),
        isFalse,
      );
    });

    test('parses system user_rotation output', () {
      expect(DeviceSystemRotationSettings.parseUserRotation('0\n'), 0);
      expect(DeviceSystemRotationSettings.parseUserRotation('3\n'), 3);
      expect(
        () => DeviceSystemRotationSettings.parseUserRotation('4\n'),
        throwsFormatException,
      );
    });
  });

  group('DeviceRotationRestoreRecord', () {
    test('round-trips JSON', () {
      final record = DeviceRotationRestoreRecord(
        deviceId: 'device:serial/one',
        capturedAt: DateTime.utc(2026, 4, 30, 10, 15),
        userRotation: const DeviceUserRotationSetting.locked(1),
        fixedToUserRotation:
            const DeviceFixedToUserRotationSetting.enabledIfNoAutoRotation(),
        ignoreOrientationRequest: true,
        accelerometerRotation: true,
        systemUserRotation: 2,
      );

      final restored = DeviceRotationRestoreRecord.fromJson(record.toJson());

      expect(restored.deviceId, record.deviceId);
      expect(restored.capturedAt, record.capturedAt);
      expect(restored.userRotation?.mode, DeviceUserRotationMode.locked);
      expect(restored.userRotation?.rotation, 1);
      expect(
        restored.fixedToUserRotation?.mode,
        DeviceFixedToUserRotationMode.enabledIfNoAutoRotation,
      );
      expect(restored.ignoreOrientationRequest, isTrue);
      expect(restored.accelerometerRotation, isTrue);
      expect(restored.systemUserRotation, 2);
    });

    test('uses a filesystem-safe file name', () {
      final fileName = DeviceRotationRestoreRecord.fileNameForDeviceId(
        'usb:1/device:ABC/DEF',
      );

      expect(fileName, endsWith('.json'));
      expect(fileName, isNot(contains('/')));
      expect(fileName, isNot(contains(r'\')));
      expect(fileName, isNot(contains(':')));
    });
  });

  group('ScrcpyControlMessage', () {
    test('builds rotate-device packet', () {
      expect(ScrcpyControlMessage.rotateDevicePacket(), [11]);
    });
  });

  group('DevicePowerCommands', () {
    test('builds safe wake-up command', () {
      expect(DevicePowerCommands.wakeUp(), [
        'shell',
        'input',
        'keyevent',
        'KEYCODE_WAKEUP',
      ]);
    });
  });

  group('ScrcpyEncoderRecoveryPlan', () {
    test('switches to software encoder before lowering profile', () {
      const plan = ScrcpyEncoderRecoveryPlan();

      final action = plan.next(
        currentProfile: DevicePreviewQualityProfile.fast,
        softwareEncoderPreferred: false,
      );

      expect(action.kind, ScrcpyEncoderRecoveryKind.softwareEncoder);
      expect(action.profile, DevicePreviewQualityProfile.fast);
      expect(action.videoEncoder, ScrcpyEncoderRecoveryPlan.softwareAvcEncoder);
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

    test(
      'uses software encoder at lowest profile when not already preferred',
      () {
        const plan = ScrcpyEncoderRecoveryPlan();

        final action = plan.next(
          currentProfile: DevicePreviewQualityProfile.ultraFast,
          softwareEncoderPreferred: false,
        );

        expect(action.kind, ScrcpyEncoderRecoveryKind.softwareEncoder);
        expect(action.profile, DevicePreviewQualityProfile.ultraFast);
        expect(
          action.videoEncoder,
          ScrcpyEncoderRecoveryPlan.softwareAvcEncoder,
        );
      },
    );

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
