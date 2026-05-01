import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../../core/utils/platform_utils.dart';

enum DevicePreviewRendererKind {
  nativeDirect,
  streamingPlayer,
  screenshotFallback,
}

enum DevicePreviewQualityProfile { ultraFast, fast, balanced, quality }

enum DevicePreviewPointerPhase { down, move, up, cancel }

class DeviceScreenSize {
  const DeviceScreenSize({required this.width, required this.height});

  final int width;
  final int height;
}

abstract final class DevicePreviewDisplayRotation {
  static int fromTurns(double turns) {
    final quarterTurns = turns * 4;
    final rotation = quarterTurns.round().remainder(4);
    return rotation < 0 ? rotation + 4 : rotation;
  }

  static double turnsFromRotation(int rotation) {
    return _normalizeRotation(rotation) / 4;
  }

  static int scrcpyRotateStepsForDelta(double deltaTurns) {
    return fromTurns(deltaTurns);
  }

  static int _normalizeRotation(int rotation) {
    final normalized = rotation.remainder(4);
    return normalized < 0 ? normalized + 4 : normalized;
  }
}

abstract final class DeviceDisplayRotation {
  static int? fromDumpsysDisplay(String output) {
    for (final match in RegExp(
      r'DisplayViewport\{[^}]*\}',
    ).allMatches(output)) {
      final viewport = match.group(0)!;
      if (!viewport.contains('type=INTERNAL')) continue;

      final rotation = _parseRotationValue(
        RegExp(r'orientation=([0-3])').firstMatch(viewport)?.group(1),
      );
      if (rotation != null) {
        return rotation;
      }
    }

    for (final line in output.split('\n')) {
      if (!line.contains('DisplayDeviceInfo{') ||
          !line.contains('type INTERNAL')) {
        continue;
      }

      final rotation = _parseRotationValue(
        RegExp(r'rotation\s+([0-3])').firstMatch(line)?.group(1),
      );
      if (rotation != null) {
        return rotation;
      }
    }

    return _parseRotationValue(
      RegExp(r'mCurrentOrientation=([0-3])').firstMatch(output)?.group(1),
    );
  }

  static int? fromDumpsysWindow(String output) {
    return _parseRotationValue(
          RegExp(
            r'mDisplayRotation=ROTATION_([0-3])',
          ).firstMatch(output)?.group(1),
        ) ??
        _parseRotationValue(
          RegExp(r'mRotation=ROTATION_([0-3])').firstMatch(output)?.group(1),
        );
  }

  static int? _parseRotationValue(String? value) {
    final rotation = int.tryParse(value ?? '');
    if (rotation == null || rotation < 0 || rotation > 3) {
      return null;
    }
    return rotation;
  }
}

abstract final class DeviceRotationWindowManagerCommands {
  static const rotationReleaseLeaseTokenPath =
      '/data/local/tmp/phone_mirror_rotation_lease_token';
  static const rotationReleaseLeaseDeadlinePath =
      '/data/local/tmp/phone_mirror_rotation_lease_deadline';
  static const rotationReleaseLeaseWatchdogPidPath =
      '/data/local/tmp/phone_mirror_rotation_lease_watchdog_pid';
  static const rotationReleaseAccelerometerRotationPath =
      '/data/local/tmp/phone_mirror_rotation_accelerometer_rotation';
  static const rotationReleaseSystemUserRotationPath =
      '/data/local/tmp/phone_mirror_rotation_system_user_rotation';
  static const rotationReleaseUserRotationPath =
      '/data/local/tmp/phone_mirror_rotation_user_rotation';
  static const rotationReleaseFixedToUserRotationPath =
      '/data/local/tmp/phone_mirror_rotation_fixed_to_user_rotation';
  static const rotationReleaseIgnoreOrientationRequestPath =
      '/data/local/tmp/phone_mirror_rotation_ignore_orientation_request';

  static List<String> readAccelerometerRotation() {
    return const [
      'shell',
      'settings',
      'get',
      'system',
      'accelerometer_rotation',
    ];
  }

  static List<String> setAccelerometerRotation(bool enabled) {
    return [
      'shell',
      'settings',
      'put',
      'system',
      'accelerometer_rotation',
      enabled ? '1' : '0',
    ];
  }

  static List<String> readSystemUserRotation() {
    return const ['shell', 'settings', 'get', 'system', 'user_rotation'];
  }

  static List<String> setSystemUserRotation(int rotation) {
    return [
      'shell',
      'settings',
      'put',
      'system',
      'user_rotation',
      '${_normalizeRotation(rotation)}',
    ];
  }

  static List<String> readUserRotation() {
    return const ['shell', 'wm', 'user-rotation'];
  }

  static List<String> lockUserRotation(int rotation) {
    return [
      'shell',
      'wm',
      'user-rotation',
      'lock',
      '${_normalizeRotation(rotation)}',
    ];
  }

  static List<String> restoreUserRotation(DeviceUserRotationSetting setting) {
    return ['shell', 'wm', 'user-rotation', ...setting.toAdbUserRotationArgs()];
  }

  static List<String> readFixedToUserRotation() {
    return const ['shell', 'wm', 'fixed-to-user-rotation'];
  }

  static List<String> restoreFixedToUserRotation(
    DeviceFixedToUserRotationSetting setting,
  ) {
    return [
      'shell',
      'wm',
      'fixed-to-user-rotation',
      setting.toAdbFixedToUserRotationArg(),
    ];
  }

  static List<String> allowOrientationRequests() {
    return setIgnoreOrientationRequest(false);
  }

  static List<String> readIgnoreOrientationRequest() {
    return const ['shell', 'wm', 'get-ignore-orientation-request'];
  }

  static List<String> setIgnoreOrientationRequest(bool ignore) {
    return [
      'shell',
      'wm',
      'set-ignore-orientation-request',
      ignore ? 'true' : 'false',
    ];
  }

  static List<List<String>> requestUserRotationOverride(int rotation) {
    return [
      setAccelerometerRotation(false),
      setSystemUserRotation(rotation),
      lockUserRotation(rotation),
      restoreFixedToUserRotation(
        const DeviceFixedToUserRotationSetting.enabled(),
      ),
      setIgnoreOrientationRequest(true),
    ];
  }

  static List<List<String>> safeReleaseRotationRequest() {
    return [
      restoreUserRotation(const DeviceUserRotationSetting.free()),
      restoreFixedToUserRotation(
        const DeviceFixedToUserRotationSetting.systemDefault(),
      ),
      allowOrientationRequests(),
    ];
  }

  static List<List<String>> restoreRotationRequest({
    DeviceUserRotationSetting? userRotation,
    DeviceFixedToUserRotationSetting? fixedToUserRotation,
    bool? ignoreOrientationRequest,
    int? systemUserRotation,
    bool? accelerometerRotation,
  }) {
    return [
      restoreUserRotation(
        userRotation ?? const DeviceUserRotationSetting.free(),
      ),
      restoreFixedToUserRotation(
        fixedToUserRotation ??
            const DeviceFixedToUserRotationSetting.systemDefault(),
      ),
      setIgnoreOrientationRequest(ignoreOrientationRequest ?? false),
      setSystemUserRotation(systemUserRotation ?? 0),
      setAccelerometerRotation(accelerometerRotation ?? true),
    ];
  }

  static List<String> renewRotationReleaseLease({
    required String token,
    required Duration ttl,
    DeviceUserRotationSetting? restoreUserRotation,
    DeviceFixedToUserRotationSetting? restoreFixedToUserRotation,
    bool? restoreIgnoreOrientationRequest,
    bool? restoreAccelerometerRotation,
    int? restoreSystemUserRotation,
    bool restartWatchdog = false,
  }) {
    final ttlSeconds = max(1, ttl.inSeconds);
    final releaseScript = _releaseRotationShellScript(allowFailure: true);
    final persistRestoreScript = [
      if (restoreUserRotation != null)
        'write_file "\$user_rotation_file" '
            '${_shellQuote(_userRotationLeaseValue(restoreUserRotation))}; ',
      if (restoreFixedToUserRotation != null)
        'write_file "\$fixed_to_user_rotation_file" '
            '${_shellQuote(restoreFixedToUserRotation.toAdbFixedToUserRotationArg())}; ',
      if (restoreIgnoreOrientationRequest != null)
        'write_file "\$ignore_orientation_request_file" '
            '${_shellQuote(restoreIgnoreOrientationRequest ? 'true' : 'false')}; ',
      if (restoreAccelerometerRotation != null)
        'write_file "\$accelerometer_file" '
            '${_shellQuote(restoreAccelerometerRotation ? '1' : '0')}; ',
      if (restoreSystemUserRotation != null)
        'write_file "\$system_user_rotation_file" '
            '${_shellQuote('${_normalizeRotation(restoreSystemUserRotation)}')}; ',
    ].join();
    final atomicWriteScript =
        'write_file() { '
        'file="\$1"; '
        'value="\$2"; '
        'tmp="\${file}.tmp.\$\$"; '
        'printf %s "\$value" > "\$tmp" && mv -f "\$tmp" "\$file"; '
        '}; ';
    final workerScript =
        'trap "" HUP; '
        'expected_token="\$1"; '
        'token_file="\$2"; '
        'deadline_file="\$3"; '
        'pid_file="\$4"; '
        'accelerometer_file="\$5"; '
        'system_user_rotation_file="\$6"; '
        'user_rotation_file="\$7"; '
        'fixed_to_user_rotation_file="\$8"; '
        'ignore_orientation_request_file="\$9"; '
        'release_rotation() { '
        'current=\$(cat "\$token_file" 2>/dev/null); '
        '[ "\$current" = "\$expected_token" ] || return 0; '
        '$releaseScript; '
        'rm -f "\$token_file" "\$deadline_file" "\$pid_file" '
        '"\$accelerometer_file" "\$system_user_rotation_file" '
        '"\$user_rotation_file" "\$fixed_to_user_rotation_file" '
        '"\$ignore_orientation_request_file"; '
        '}; '
        'while :; do '
        'current=\$(cat "\$token_file" 2>/dev/null); '
        '[ "\$current" = "\$expected_token" ] || exit 0; '
        'deadline=\$(cat "\$deadline_file" 2>/dev/null); '
        'case "\$deadline" in ""|*[!0-9]*) release_rotation; exit 0;; esac; '
        'now=\$(date +%s 2>/dev/null); '
        'case "\$now" in ""|*[!0-9]*) now=0;; esac; '
        'if [ "\$now" -ge "\$deadline" ]; then '
        'release_rotation; '
        'exit 0; '
        'fi; '
        'sleep 1; '
        'done';
    final script =
        'token=${_shellQuote(token)}; '
        'token_file=${_shellQuote(rotationReleaseLeaseTokenPath)}; '
        'deadline_file=${_shellQuote(rotationReleaseLeaseDeadlinePath)}; '
        'pid_file=${_shellQuote(rotationReleaseLeaseWatchdogPidPath)}; '
        'accelerometer_file=${_shellQuote(rotationReleaseAccelerometerRotationPath)}; '
        'system_user_rotation_file=${_shellQuote(rotationReleaseSystemUserRotationPath)}; '
        'user_rotation_file=${_shellQuote(rotationReleaseUserRotationPath)}; '
        'fixed_to_user_rotation_file=${_shellQuote(rotationReleaseFixedToUserRotationPath)}; '
        'ignore_orientation_request_file=${_shellQuote(rotationReleaseIgnoreOrientationRequestPath)}; '
        'ttl=$ttlSeconds; '
        'restart_watchdog=${restartWatchdog ? '1' : '0'}; '
        'now=\$(date +%s 2>/dev/null); '
        'case "\$now" in ""|*[!0-9]*) now=0;; esac; '
        'deadline=\$((now + ttl)); '
        '$atomicWriteScript'
        'write_file "\$token_file" "\$token"; '
        'write_file "\$deadline_file" "\$deadline"; '
        '$persistRestoreScript'
        'pid_entry=\$(cat "\$pid_file" 2>/dev/null); '
        'pid_token=\${pid_entry%% *}; '
        'pid=\${pid_entry#* }; '
        '[ "\$pid" = "\$pid_entry" ] && pid=; '
        'case "\$pid" in ""|*[!0-9]*) pid=;; esac; '
        'if [ -n "\$pid" ] && kill -0 "\$pid" 2>/dev/null; then '
        'if [ "\$pid_token" = "\$token" ]; then '
        'if [ "\$restart_watchdog" = "1" ]; then '
        'kill "\$pid" 2>/dev/null || true; '
        'else exit 0; fi; '
        'fi; '
        'fi; '
        'nohup sh -c ${_shellQuote(workerScript)} '
        'lease "\$token" "\$token_file" "\$deadline_file" "\$pid_file" '
        '"\$accelerometer_file" "\$system_user_rotation_file" '
        '"\$user_rotation_file" "\$fixed_to_user_rotation_file" '
        '"\$ignore_orientation_request_file" '
        '>/dev/null 2>&1 & '
        'write_file "\$pid_file" "\$token \$!"';

    return ['shell', 'sh', '-c', script];
  }

  static List<String> startRotationReleaseGuard({required String token}) {
    final releaseScript = _releaseRotationShellScript(allowFailure: true);
    final script =
        'token=${_shellQuote(token)}; '
        'token_file=${_shellQuote(rotationReleaseLeaseTokenPath)}; '
        'deadline_file=${_shellQuote(rotationReleaseLeaseDeadlinePath)}; '
        'pid_file=${_shellQuote(rotationReleaseLeaseWatchdogPidPath)}; '
        'accelerometer_file=${_shellQuote(rotationReleaseAccelerometerRotationPath)}; '
        'system_user_rotation_file=${_shellQuote(rotationReleaseSystemUserRotationPath)}; '
        'user_rotation_file=${_shellQuote(rotationReleaseUserRotationPath)}; '
        'fixed_to_user_rotation_file=${_shellQuote(rotationReleaseFixedToUserRotationPath)}; '
        'ignore_orientation_request_file=${_shellQuote(rotationReleaseIgnoreOrientationRequestPath)}; '
        'write_file() { '
        'file="\$1"; '
        'value="\$2"; '
        'tmp="\${file}.tmp.\$\$"; '
        'printf %s "\$value" > "\$tmp" && mv -f "\$tmp" "\$file"; '
        '}; '
        'release_rotation() { '
        'current=\$(cat "\$token_file" 2>/dev/null); '
        'if [ "\$current" = "\$token" ]; then '
        '$releaseScript; '
        'rm -f "\$token_file" "\$deadline_file" "\$pid_file" '
        '"\$accelerometer_file" "\$system_user_rotation_file" '
        '"\$user_rotation_file" "\$fixed_to_user_rotation_file" '
        '"\$ignore_orientation_request_file"; '
        'fi; '
        '}; '
        'trap release_rotation HUP INT TERM EXIT; '
        'write_file "\$token_file" "\$token"; '
        'while :; do '
        'current=\$(cat "\$token_file" 2>/dev/null); '
        '[ "\$current" = "\$token" ] || exit 0; '
        'sleep 1; '
        'done';

    return ['shell', 'sh', '-c', script];
  }

  static List<String> clearRotationReleaseLease() {
    return const [
      'shell',
      'rm',
      '-f',
      rotationReleaseLeaseTokenPath,
      rotationReleaseLeaseDeadlinePath,
      rotationReleaseLeaseWatchdogPidPath,
      rotationReleaseAccelerometerRotationPath,
      rotationReleaseSystemUserRotationPath,
      rotationReleaseUserRotationPath,
      rotationReleaseFixedToUserRotationPath,
      rotationReleaseIgnoreOrientationRequestPath,
    ];
  }

  static int _normalizeRotation(int rotation) {
    return DevicePreviewDisplayRotation.fromTurns(rotation / 4);
  }

  static String _shellQuote(String value) {
    return "'${value.replaceAll("'", r"'\''")}'";
  }

  static String _userRotationLeaseValue(DeviceUserRotationSetting setting) {
    return switch (setting.mode) {
      DeviceUserRotationMode.free => 'free',
      DeviceUserRotationMode.locked => 'lock ${setting.rotation ?? 0}',
    };
  }

  static String _releaseRotationShellScript({required bool allowFailure}) {
    final failureSuffix = allowFailure ? ' || true' : '';
    final restoreUserRotation =
        'restore_user_rotation=\$(cat "\$user_rotation_file" 2>/dev/null); '
        'restore_user_mode=\${restore_user_rotation%% *}; '
        'restore_user_value=\${restore_user_rotation#* }; '
        'case "\$restore_user_mode" in '
        'free) wm user-rotation free$failureSuffix ;; '
        'lock|locked) case "\$restore_user_value" in '
        '[0-3]) wm user-rotation lock "\$restore_user_value"'
        '$failureSuffix ;; '
        '*) wm user-rotation free$failureSuffix ;; '
        'esac ;; '
        '*) wm user-rotation free$failureSuffix ;; '
        'esac';
    final restoreFixedToUserRotation =
        'restore_fixed_to_user_rotation=\$(cat '
        '"\$fixed_to_user_rotation_file" 2>/dev/null); '
        'case "\$restore_fixed_to_user_rotation" in '
        'enabled|disabled|default|enabled_if_no_auto_rotation) '
        'wm fixed-to-user-rotation "\$restore_fixed_to_user_rotation"'
        '$failureSuffix ;; '
        '*) wm fixed-to-user-rotation default$failureSuffix ;; '
        'esac';
    final restoreIgnoreOrientationRequest =
        'restore_ignore_orientation_request=\$(cat '
        '"\$ignore_orientation_request_file" 2>/dev/null); '
        'case "\$restore_ignore_orientation_request" in '
        'true|false) wm set-ignore-orientation-request '
        '"\$restore_ignore_orientation_request"$failureSuffix ;; '
        '1) wm set-ignore-orientation-request true$failureSuffix ;; '
        '0) wm set-ignore-orientation-request false$failureSuffix ;; '
        '*) wm set-ignore-orientation-request false$failureSuffix ;; '
        'esac';
    final restoreSystemUserRotation =
        'restore_user_rotation=\$(cat "\$system_user_rotation_file" 2>/dev/null); '
        'case "\$restore_user_rotation" in [0-3]) '
        'settings put system user_rotation "\$restore_user_rotation"'
        '$failureSuffix ;; '
        '*) settings put system user_rotation 0$failureSuffix ;; '
        'esac';
    final restoreAccelerometerRotation =
        'restore_accelerometer=\$(cat "\$accelerometer_file" 2>/dev/null); '
        'case "\$restore_accelerometer" in '
        '0|1) settings put system accelerometer_rotation "\$restore_accelerometer"'
        '$failureSuffix ;; '
        '*) settings put system accelerometer_rotation 1$failureSuffix ;; '
        'esac';

    return [
      restoreUserRotation,
      restoreFixedToUserRotation,
      restoreIgnoreOrientationRequest,
      restoreSystemUserRotation,
      restoreAccelerometerRotation,
    ].join('; ');
  }
}

enum DeviceUserRotationMode { free, locked }

class DeviceUserRotationSetting {
  const DeviceUserRotationSetting.free()
    : mode = DeviceUserRotationMode.free,
      rotation = null;

  const DeviceUserRotationSetting.locked(int this.rotation)
    : assert(rotation >= 0 && rotation <= 3),
      mode = DeviceUserRotationMode.locked;

  final DeviceUserRotationMode mode;
  final int? rotation;

  static DeviceUserRotationSetting parse(String output) {
    final normalized = output.trim().toLowerCase();
    final parts = normalized
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);

    if (parts.isEmpty) {
      throw const FormatException('Empty user rotation output.');
    }

    return switch (parts.first) {
      'free' => const DeviceUserRotationSetting.free(),
      'lock' ||
      'locked' => DeviceUserRotationSetting.locked(_parseRotation(parts)),
      _ => throw FormatException('Unknown user rotation output: $output'),
    };
  }

  factory DeviceUserRotationSetting.fromJson(Map<String, Object?> json) {
    final mode = json['mode'] as String?;
    return switch (mode) {
      'free' => const DeviceUserRotationSetting.free(),
      'locked' => DeviceUserRotationSetting.locked(_readRotation(json)),
      _ => throw FormatException('Unknown user rotation JSON mode: $mode'),
    };
  }

  Map<String, Object?> toJson() {
    return switch (mode) {
      DeviceUserRotationMode.free => const {'mode': 'free'},
      DeviceUserRotationMode.locked => {
        'mode': 'locked',
        'rotation': rotation ?? 0,
      },
    };
  }

  List<String> toAdbUserRotationArgs() {
    return switch (mode) {
      DeviceUserRotationMode.free => const ['free'],
      DeviceUserRotationMode.locked => ['lock', '${rotation ?? 0}'],
    };
  }

  static int _parseRotation(List<String> parts) {
    if (parts.length < 2) {
      return 0;
    }
    final rotation = int.tryParse(parts[1]);
    if (rotation == null || rotation < 0 || rotation > 3) {
      throw FormatException('Invalid user rotation: ${parts[1]}');
    }
    return rotation;
  }

  static int _readRotation(Map<String, Object?> json) {
    final rotation = (json['rotation'] as num?)?.toInt() ?? 0;
    if (rotation < 0 || rotation > 3) {
      throw FormatException('Invalid user rotation JSON value: $rotation');
    }
    return rotation;
  }
}

enum DeviceFixedToUserRotationMode {
  enabled,
  disabled,
  systemDefault,
  enabledIfNoAutoRotation,
}

class DeviceFixedToUserRotationSetting {
  const DeviceFixedToUserRotationSetting.enabled()
    : mode = DeviceFixedToUserRotationMode.enabled;

  const DeviceFixedToUserRotationSetting.disabled()
    : mode = DeviceFixedToUserRotationMode.disabled;

  const DeviceFixedToUserRotationSetting.systemDefault()
    : mode = DeviceFixedToUserRotationMode.systemDefault;

  const DeviceFixedToUserRotationSetting.enabledIfNoAutoRotation()
    : mode = DeviceFixedToUserRotationMode.enabledIfNoAutoRotation;

  final DeviceFixedToUserRotationMode mode;

  static DeviceFixedToUserRotationSetting parse(String output) {
    final normalized = output.trim().toLowerCase();
    final parts = normalized
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);

    if (parts.isEmpty) {
      throw const FormatException('Empty fixed-to-user-rotation output.');
    }

    return switch (parts.first) {
      'enabled' => const DeviceFixedToUserRotationSetting.enabled(),
      'disabled' => const DeviceFixedToUserRotationSetting.disabled(),
      'default' => const DeviceFixedToUserRotationSetting.systemDefault(),
      'enabled_if_no_auto_rotation' =>
        const DeviceFixedToUserRotationSetting.enabledIfNoAutoRotation(),
      _ => throw FormatException(
        'Unknown fixed-to-user-rotation output: $output',
      ),
    };
  }

  factory DeviceFixedToUserRotationSetting.fromJson(Map<String, Object?> json) {
    final mode = json['mode'] as String?;
    return switch (mode) {
      'enabled' => const DeviceFixedToUserRotationSetting.enabled(),
      'disabled' => const DeviceFixedToUserRotationSetting.disabled(),
      'default' => const DeviceFixedToUserRotationSetting.systemDefault(),
      'enabled_if_no_auto_rotation' =>
        const DeviceFixedToUserRotationSetting.enabledIfNoAutoRotation(),
      _ => throw FormatException(
        'Unknown fixed-to-user-rotation JSON mode: $mode',
      ),
    };
  }

  Map<String, Object?> toJson() {
    return switch (mode) {
      DeviceFixedToUserRotationMode.enabled => const {'mode': 'enabled'},
      DeviceFixedToUserRotationMode.disabled => const {'mode': 'disabled'},
      DeviceFixedToUserRotationMode.systemDefault => const {'mode': 'default'},
      DeviceFixedToUserRotationMode.enabledIfNoAutoRotation => const {
        'mode': 'enabled_if_no_auto_rotation',
      },
    };
  }

  String toAdbFixedToUserRotationArg() {
    return switch (mode) {
      DeviceFixedToUserRotationMode.enabled => 'enabled',
      DeviceFixedToUserRotationMode.disabled => 'disabled',
      DeviceFixedToUserRotationMode.systemDefault => 'default',
      DeviceFixedToUserRotationMode.enabledIfNoAutoRotation =>
        'enabled_if_no_auto_rotation',
    };
  }
}

abstract final class DeviceIgnoreOrientationRequestSetting {
  static bool parse(String output) {
    final normalized = output.trim().toLowerCase();
    final value =
        RegExp(r'\b(true|false)\b').firstMatch(normalized)?.group(1) ??
        RegExp(r'\b(1|0)\b').firstMatch(normalized)?.group(1);

    return switch (value) {
      'true' || '1' => true,
      'false' || '0' => false,
      _ => throw FormatException(
        'Unknown ignore-orientation-request output: $output',
      ),
    };
  }
}

abstract final class DeviceSystemRotationSettings {
  static bool parseAccelerometerRotation(String output) {
    final normalized = output.trim().toLowerCase();
    return switch (normalized) {
      '1' || 'true' => true,
      '0' || 'false' => false,
      _ => throw FormatException(
        'Unknown accelerometer_rotation output: $output',
      ),
    };
  }

  static int parseUserRotation(String output) {
    final rotation = int.tryParse(output.trim());
    if (rotation == null || rotation < 0 || rotation > 3) {
      throw FormatException('Invalid system user_rotation output: $output');
    }
    return rotation;
  }
}

class DeviceRotationRestoreRecord {
  const DeviceRotationRestoreRecord({
    required this.deviceId,
    required this.capturedAt,
    this.userRotation,
    this.fixedToUserRotation,
    this.ignoreOrientationRequest,
    this.accelerometerRotation,
    this.systemUserRotation,
  });

  final String deviceId;
  final DateTime capturedAt;
  final DeviceUserRotationSetting? userRotation;
  final DeviceFixedToUserRotationSetting? fixedToUserRotation;
  final bool? ignoreOrientationRequest;
  final bool? accelerometerRotation;
  final int? systemUserRotation;

  factory DeviceRotationRestoreRecord.fromJson(Map<String, Object?> json) {
    final deviceId = json['deviceId'] as String?;
    final capturedAt = json['capturedAt'] as String?;
    if (deviceId == null || deviceId.isEmpty || capturedAt == null) {
      throw const FormatException('Invalid rotation restore record.');
    }

    final userRotation = json['userRotation'];
    final fixedToUserRotation = json['fixedToUserRotation'];
    final ignoreOrientationRequest = json['ignoreOrientationRequest'];
    final accelerometerRotation = json['accelerometerRotation'];

    return DeviceRotationRestoreRecord(
      deviceId: deviceId,
      capturedAt: DateTime.parse(capturedAt),
      userRotation: userRotation is Map
          ? DeviceUserRotationSetting.fromJson(
              Map<String, Object?>.from(userRotation),
            )
          : null,
      fixedToUserRotation: fixedToUserRotation is Map
          ? DeviceFixedToUserRotationSetting.fromJson(
              Map<String, Object?>.from(fixedToUserRotation),
            )
          : null,
      ignoreOrientationRequest: ignoreOrientationRequest is bool
          ? ignoreOrientationRequest
          : null,
      accelerometerRotation: accelerometerRotation is bool
          ? accelerometerRotation
          : null,
      systemUserRotation: _readNullableSystemUserRotation(
        json['systemUserRotation'],
      ),
    );
  }

  Map<String, Object?> toJson() {
    return {
      'deviceId': deviceId,
      'capturedAt': capturedAt.toIso8601String(),
      if (userRotation != null) 'userRotation': userRotation!.toJson(),
      if (fixedToUserRotation != null)
        'fixedToUserRotation': fixedToUserRotation!.toJson(),
      if (ignoreOrientationRequest != null)
        'ignoreOrientationRequest': ignoreOrientationRequest,
      if (accelerometerRotation != null)
        'accelerometerRotation': accelerometerRotation,
      if (systemUserRotation != null) 'systemUserRotation': systemUserRotation,
    };
  }

  static String fileNameForDeviceId(String deviceId) {
    final encoded = base64Url.encode(utf8.encode(deviceId)).replaceAll('=', '');
    return '$encoded.json';
  }

  static int? _readNullableSystemUserRotation(Object? value) {
    if (value == null) {
      return null;
    }
    if (value is! num) {
      throw const FormatException('Invalid system user_rotation JSON value.');
    }
    final rotation = value.toInt();
    if (rotation < 0 || rotation > 3) {
      throw FormatException('Invalid system user_rotation JSON value: $value');
    }
    return rotation;
  }
}

abstract final class ScrcpyControlMessage {
  static const int rotateDeviceType = 11;

  static Uint8List rotateDevicePacket() {
    return Uint8List.fromList(const [rotateDeviceType]);
  }
}

abstract final class DevicePowerCommands {
  static List<String> wakeUp() {
    return const ['shell', 'input', 'keyevent', 'KEYCODE_WAKEUP'];
  }
}

extension DevicePreviewQualityProfileX on DevicePreviewQualityProfile {
  int get maxSize => switch (this) {
    DevicePreviewQualityProfile.ultraFast => 360,
    DevicePreviewQualityProfile.fast => 540,
    DevicePreviewQualityProfile.balanced => 960,
    DevicePreviewQualityProfile.quality => 1280,
  };

  int get videoBitRate => switch (this) {
    DevicePreviewQualityProfile.ultraFast => 2000000,
    DevicePreviewQualityProfile.fast => 4000000,
    DevicePreviewQualityProfile.balanced => 12000000,
    DevicePreviewQualityProfile.quality => 20000000,
  };

  int get maxFps => switch (this) {
    DevicePreviewQualityProfile.ultraFast => 60,
    DevicePreviewQualityProfile.fast => 60,
    DevicePreviewQualityProfile.balanced => 60,
    DevicePreviewQualityProfile.quality => 60,
  };

  String get label => switch (this) {
    DevicePreviewQualityProfile.ultraFast => 'ultra',
    DevicePreviewQualityProfile.fast => 'fast',
    DevicePreviewQualityProfile.balanced => 'balanced',
    DevicePreviewQualityProfile.quality => 'quality',
  };

  DevicePreviewQualityProfile? get fasterProfile => switch (this) {
    DevicePreviewQualityProfile.ultraFast => null,
    DevicePreviewQualityProfile.fast => DevicePreviewQualityProfile.ultraFast,
    DevicePreviewQualityProfile.balanced => DevicePreviewQualityProfile.fast,
    DevicePreviewQualityProfile.quality => DevicePreviewQualityProfile.balanced,
  };
}

enum ScrcpyEncoderRecoveryKind {
  lowerProfile,
  softwareEncoder,
  screenrecordFallback,
}

class ScrcpyEncoderRecoveryAction {
  const ScrcpyEncoderRecoveryAction({
    required this.kind,
    required this.profile,
    this.videoEncoder,
  });

  final ScrcpyEncoderRecoveryKind kind;
  final DevicePreviewQualityProfile profile;
  final String? videoEncoder;
}

class ScrcpyEncoderRecoveryPlan {
  const ScrcpyEncoderRecoveryPlan();

  static const softwareAvcEncoder = 'c2.android.avc.encoder';

  ScrcpyEncoderRecoveryAction next({
    required DevicePreviewQualityProfile currentProfile,
    required bool softwareEncoderPreferred,
  }) {
    if (!softwareEncoderPreferred) {
      return ScrcpyEncoderRecoveryAction(
        kind: ScrcpyEncoderRecoveryKind.softwareEncoder,
        profile: currentProfile,
        videoEncoder: softwareAvcEncoder,
      );
    }

    final fasterProfile = currentProfile.fasterProfile;
    if (fasterProfile != null) {
      return ScrcpyEncoderRecoveryAction(
        kind: ScrcpyEncoderRecoveryKind.lowerProfile,
        profile: fasterProfile,
        videoEncoder: softwareAvcEncoder,
      );
    }

    return ScrcpyEncoderRecoveryAction(
      kind: ScrcpyEncoderRecoveryKind.screenrecordFallback,
      profile: currentProfile,
      videoEncoder: null,
    );
  }
}

class DevicePreviewStreamSession {
  DevicePreviewStreamSession._({
    required this.uri,
    required this.backendName,
    required this.preferredRenderer,
    required this.aspectRatio,
    required this.videoWidth,
    required this.videoHeight,
    required this.adbInputScreenSize,
    required Future<void> Function() stop,
    required this.errors,
    required String? controlHost,
    required int? controlPort,
    int? controlInputWidth,
    int? controlInputHeight,
    bool forceControlInputSize = false,
    _ScrcpyControlClient? controlClient,
    this.nativeStreamHost,
    this.nativeStreamPort,
  }) : _stop = stop,
       _controlHost = controlHost,
       _controlPort = controlPort,
       _controlInputWidth = controlInputWidth,
       _controlInputHeight = controlInputHeight,
       _forceControlInputSize = forceControlInputSize,
       _controlClient = controlClient;

  final Uri? uri;
  final String backendName;
  final DevicePreviewRendererKind preferredRenderer;
  final double? aspectRatio;
  final int? videoWidth;
  final int? videoHeight;
  final DeviceScreenSize? adbInputScreenSize;
  final Stream<String> errors;
  final String? nativeStreamHost;
  final int? nativeStreamPort;
  final Future<void> Function() _stop;
  final String? _controlHost;
  final int? _controlPort;
  final int? _controlInputWidth;
  final int? _controlInputHeight;
  final bool _forceControlInputSize;
  _ScrcpyControlClient? _controlClient;
  Future<_ScrcpyControlClient>? _controlClientConnecting;
  String? _lastSyncedClipboardText;
  bool _controlDisabled = false;

  Future<void> stop() async {
    await _controlClient?.close();
    _controlClient = null;
    _controlClientConnecting = null;
    await _stop();
  }

  Future<void> ensureControlConnected({String? host, int? port}) async {
    if (_controlDisabled || _controlHost == null || _controlPort == null) {
      return;
    }
    if ((host != null && host != _controlHost) ||
        (port != null && port != _controlPort)) {
      return;
    }
    await _ensureControlClient();
  }

  Future<void> syncClipboardText(String? text) async {
    if (_controlDisabled || _controlHost == null || _controlPort == null) {
      return;
    }
    if (text == null || text.isEmpty || text == _lastSyncedClipboardText) {
      return;
    }
    final client = await _ensureControlClient();
    await client.setClipboard(text);
    _lastSyncedClipboardText = text;
  }

  Future<bool> rotateDevice() async {
    if (_controlDisabled || _controlHost == null || _controlPort == null) {
      return false;
    }

    try {
      final client = await _ensureControlClient();
      await client.rotateDevice();
    } catch (_) {
      await disableControl();
      rethrow;
    }
    return true;
  }

  Future<bool> injectPointer({
    required DevicePreviewPointerPhase phase,
    required double normalizedX,
    required double normalizedY,
    required int videoWidth,
    required int videoHeight,
  }) async {
    final controlWidth = _resolveControlInputDimension(
      eventDimension: videoWidth,
      fallbackDimension: _controlInputWidth,
    );
    final controlHeight = _resolveControlInputDimension(
      eventDimension: videoHeight,
      fallbackDimension: _controlInputHeight,
    );

    if (_controlDisabled ||
        _controlHost == null ||
        _controlPort == null ||
        controlWidth <= 0 ||
        controlHeight <= 0) {
      return false;
    }

    try {
      final client = await _ensureControlClient();
      await client.injectTouch(
        phase: phase,
        normalizedX: normalizedX,
        normalizedY: normalizedY,
        videoWidth: controlWidth,
        videoHeight: controlHeight,
      );
    } catch (_) {
      await disableControl();
      rethrow;
    }
    return true;
  }

  Future<bool> injectScroll({
    required double normalizedX,
    required double normalizedY,
    required double hScroll,
    required double vScroll,
    required int videoWidth,
    required int videoHeight,
  }) async {
    final controlWidth = _resolveControlInputDimension(
      eventDimension: videoWidth,
      fallbackDimension: _controlInputWidth,
    );
    final controlHeight = _resolveControlInputDimension(
      eventDimension: videoHeight,
      fallbackDimension: _controlInputHeight,
    );

    if (_controlDisabled ||
        _controlHost == null ||
        _controlPort == null ||
        controlWidth <= 0 ||
        controlHeight <= 0) {
      return false;
    }

    try {
      final client = await _ensureControlClient();
      await client.injectScroll(
        normalizedX: normalizedX,
        normalizedY: normalizedY,
        hScroll: hScroll,
        vScroll: vScroll,
        videoWidth: controlWidth,
        videoHeight: controlHeight,
      );
    } catch (_) {
      await disableControl();
      rethrow;
    }
    return true;
  }

  Future<void> disableControl() async {
    _controlDisabled = true;
    final client = _controlClient;
    _controlClient = null;
    _controlClientConnecting = null;
    await client?.close();
  }

  int _resolveControlInputDimension({
    required int eventDimension,
    required int? fallbackDimension,
  }) {
    if (_forceControlInputSize) {
      return fallbackDimension ?? eventDimension;
    }
    return eventDimension > 0 ? eventDimension : fallbackDimension ?? 0;
  }

  Future<_ScrcpyControlClient> _ensureControlClient() {
    final controlHost = _controlHost;
    final controlPort = _controlPort;
    if (_controlDisabled || controlHost == null || controlPort == null) {
      return Future.error(StateError('Preview control socket is unavailable.'));
    }

    final client = _controlClient;
    if (client != null) {
      return Future.value(client);
    }

    final connecting = _controlClientConnecting;
    if (connecting != null) {
      return connecting;
    }

    final next = _ScrcpyControlClient.connect(controlHost, controlPort).then(
      (client) {
        if (_controlDisabled) {
          _controlClientConnecting = null;
          unawaited(client.close());
          throw StateError('Preview control socket is unavailable.');
        }
        _controlClient = client;
        _controlClientConnecting = null;
        return client;
      },
      onError: (Object error, StackTrace stackTrace) {
        _controlClientConnecting = null;
        throw error;
      },
    );

    _controlClientConnecting = next;
    return next;
  }
}

class _ScrcpyControlClient {
  _ScrcpyControlClient._(this._socket, this._discardSub);

  final Socket _socket;
  final StreamSubscription<List<int>> _discardSub;
  Future<void> _writeQueue = Future.value();

  static const _typeInjectTouchEvent = 2;
  static const _typeInjectScrollEvent = 3;
  static const _typeSetClipboard = 9;
  static const _pointerIdGenericFinger = 0xfffffffffffffffe;
  static const _sequenceInvalid = 0xffffffffffffffff;
  static const _maxClipboardTextBytes = (1 << 18) - 14;

  static Future<_ScrcpyControlClient> connect(
    String host,
    int port, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final socket = await Socket.connect(host, port, timeout: timeout);
    socket.setOption(SocketOption.tcpNoDelay, true);

    final discardSub = socket.listen((_) {}, onError: (_) {});

    return _ScrcpyControlClient._(socket, discardSub);
  }

  Future<void> close() async {
    await _discardSub.cancel();
    _socket.destroy();
  }

  Future<void> injectTouch({
    required DevicePreviewPointerPhase phase,
    required double normalizedX,
    required double normalizedY,
    required int videoWidth,
    required int videoHeight,
  }) {
    final x = (normalizedX.clamp(0.0, 1.0) * (videoWidth - 1)).round().clamp(
      0,
      videoWidth - 1,
    );
    final y = (normalizedY.clamp(0.0, 1.0) * (videoHeight - 1)).round().clamp(
      0,
      videoHeight - 1,
    );

    final action = switch (phase) {
      DevicePreviewPointerPhase.down => 0,
      DevicePreviewPointerPhase.up => 1,
      DevicePreviewPointerPhase.move => 2,
      DevicePreviewPointerPhase.cancel => 3,
    };

    final pressure =
        phase == DevicePreviewPointerPhase.up ||
            phase == DevicePreviewPointerPhase.cancel
        ? 0
        : 0xffff;

    final data = ByteData(32)
      ..setUint8(0, _typeInjectTouchEvent)
      ..setUint8(1, action)
      ..setUint64(2, _pointerIdGenericFinger)
      ..setInt32(10, x)
      ..setInt32(14, y)
      ..setUint16(18, videoWidth)
      ..setUint16(20, videoHeight)
      ..setUint16(22, pressure)
      ..setUint32(24, 0)
      ..setUint32(28, 0);

    return _write(data.buffer.asUint8List());
  }

  Future<void> injectScroll({
    required double normalizedX,
    required double normalizedY,
    required double hScroll,
    required double vScroll,
    required int videoWidth,
    required int videoHeight,
  }) {
    final x = (normalizedX.clamp(0.0, 1.0) * (videoWidth - 1)).round().clamp(
      0,
      videoWidth - 1,
    );
    final y = (normalizedY.clamp(0.0, 1.0) * (videoHeight - 1)).round().clamp(
      0,
      videoHeight - 1,
    );

    final data = ByteData(21)
      ..setUint8(0, _typeInjectScrollEvent)
      ..setInt32(1, x)
      ..setInt32(5, y)
      ..setUint16(9, videoWidth)
      ..setUint16(11, videoHeight)
      ..setInt16(13, _scrollToI16FixedPoint(hScroll))
      ..setInt16(15, _scrollToI16FixedPoint(vScroll))
      ..setUint32(17, 0);

    return _write(data.buffer.asUint8List());
  }

  Future<void> setClipboard(String text) {
    final textBytes = _truncateUtf8(text, _maxClipboardTextBytes);
    final data = ByteData(14 + textBytes.length)
      ..setUint8(0, _typeSetClipboard)
      ..setUint64(1, _sequenceInvalid)
      ..setUint8(9, 0)
      ..setUint32(10, textBytes.length);

    data.buffer.asUint8List().setAll(14, textBytes);
    return _write(data.buffer.asUint8List());
  }

  Future<void> rotateDevice() {
    return _write(ScrcpyControlMessage.rotateDevicePacket());
  }

  Future<void> _write(Uint8List data, {bool flush = true}) {
    final write = _writeQueue.then((_) {
      _socket.add(data);
      if (flush) {
        return _socket.flush();
      }
    });

    _writeQueue = write.catchError((_) {});
    return write;
  }

  static int _scrollToI16FixedPoint(double value) {
    final normalized = ((value.isFinite ? value : 0.0) / 16)
        .clamp(-1.0, 1.0)
        .toDouble();
    return (normalized * 32768).round().clamp(-32768, 32767).toInt();
  }

  Uint8List _truncateUtf8(String text, int maxBytes) {
    final bytes = utf8.encode(text);
    if (bytes.length <= maxBytes) {
      return Uint8List.fromList(bytes);
    }

    final builder = BytesBuilder(copy: false);
    for (final rune in text.runes) {
      final next = utf8.encode(String.fromCharCode(rune));
      if (builder.length + next.length > maxBytes) {
        break;
      }
      builder.add(next);
    }

    return builder.takeBytes();
  }
}

class DeviceRotationReleaseGuard {
  DeviceRotationReleaseGuard._({
    required Process process,
    required this.deviceId,
    required this.transportId,
    required this.token,
  }) : _process = process {
    unawaited(_process.stdout.drain<void>().catchError((_) {}));
    unawaited(_process.stderr.drain<void>().catchError((_) {}));
  }

  final String deviceId;
  final int? transportId;
  final String token;
  final Process _process;
  bool _stopped = false;

  Future<int> get exitCode => _process.exitCode;

  Future<void> stop() async {
    if (_stopped) {
      return;
    }
    _stopped = true;

    try {
      _process.kill(ProcessSignal.sigterm);
    } catch (_) {}

    try {
      await _process.exitCode.timeout(const Duration(milliseconds: 700));
      return;
    } on TimeoutException {
      try {
        _process.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }

    try {
      await _process.exitCode.timeout(const Duration(milliseconds: 700));
    } catch (_) {}
  }
}

class DevicePreviewService {
  const DevicePreviewService(this._paths);

  final PlatformPaths _paths;

  static final Random _rotationLeaseRandom = Random();
  static const rotationReleaseLeaseTtl = Duration(seconds: 5);
  static const _scrcpyVersion = '3.3.4';
  static const _scrcpyAssetPath =
      'assets/third_party/scrcpy/scrcpy-server-v3.3.4.jar';
  static const _scrcpyDevicePath =
      '/data/local/tmp/phone-mirror-scrcpy-server-v3.3.4.jar';

  static const _fallbackScreenrecordProfiles = <_ScreenrecordProfile>[
    _ScreenrecordProfile(width: 720, height: 1280, bitRate: '4000000'),
    _ScreenrecordProfile(width: 540, height: 960, bitRate: '2500000'),
  ];

  String newRotationReleaseToken() {
    return _newRotationReleaseLeaseToken();
  }

  Future<DevicePreviewStreamSession> startStream(
    String deviceId, {
    int? transportId,
    DevicePreviewQualityProfile profile = DevicePreviewQualityProfile.balanced,
    DevicePreviewRendererKind preferredRenderer =
        DevicePreviewRendererKind.streamingPlayer,
    String? videoEncoder,
    bool forceScreenrecord = false,
    int? displayRotation,
    bool allowScreenrecordFallback = true,
  }) async {
    if (forceScreenrecord) {
      return _startScreenrecordStream(
        deviceId,
        transportId: transportId,
        preferredRenderer: preferredRenderer,
        displayRotation: displayRotation,
      );
    }

    try {
      return await _startScrcpyStream(
        deviceId,
        transportId: transportId,
        profile: profile,
        preferredRenderer: preferredRenderer,
        videoEncoder: videoEncoder,
        displayRotation: displayRotation,
      );
    } catch (e) {
      if (allowScreenrecordFallback && isScrcpyEncoderCrash(e)) {
        return _startScreenrecordStream(
          deviceId,
          transportId: transportId,
          preferredRenderer: preferredRenderer,
          displayRotation: displayRotation,
        );
      }
      rethrow;
    }
  }

  static bool isScrcpyEncoderCrash(Object error) {
    final message = error.toString().toLowerCase();
    final hasEncoderContext =
        message.contains('creating encoder by name') ||
        message.contains('using video encoder') ||
        message.contains('video encoder') ||
        message.contains('video_encoder');
    final hasNativeCrash =
        message.contains('stack corruption detected') ||
        message.contains('-fstack-protector') ||
        message.contains('aborted');

    return hasEncoderContext && hasNativeCrash;
  }

  Future<DevicePreviewStreamSession> _startScrcpyStream(
    String deviceId, {
    int? transportId,
    required DevicePreviewQualityProfile profile,
    required DevicePreviewRendererKind preferredRenderer,
    String? videoEncoder,
    int? displayRotation,
  }) async {
    final adbPath = _adbPath;
    final localJarPath = await _ensureScrcpyServerAsset();
    final localPort = await _reserveTcpPort();
    final scid = Random().nextInt(0x7fffffff);
    final scidHex = scid.toRadixString(16).padLeft(8, '0');
    final socketName = 'scrcpy_$scidHex';
    final serverLogs = StringBuffer();
    final errors = StreamController<String>.broadcast();

    HttpServer? httpServer;
    _BufferedSocketRelay? relay;
    Socket? upstreamSocket;
    Process? serverProcess;
    StreamSubscription<String>? stdoutSub;
    StreamSubscription<String>? stderrSub;
    _ScrcpyControlClient? controlClient;
    var stopped = false;

    final screenSize = await _tryReadScreenSize(
      deviceId,
      transportId: transportId,
    );
    final displayScreenSize = _screenSizeForRotation(
      screenSize,
      displayRotation,
    );

    final maxVideoSize = Platform.isMacOS ? profile.maxSize : 720;
    final streamSize = displayScreenSize == null
        ? null
        : _scaledVideoSize(displayScreenSize, maxLongSide: maxVideoSize);
    final frameSize = screenSize == null
        ? null
        : _scaledVideoSize(screenSize, maxLongSide: maxVideoSize);
    final frameAspectRatio = frameSize == null
        ? null
        : frameSize.width / frameSize.height;

    Future<void> cleanup() async {
      stopped = true;

      try {
        await controlClient?.close();
      } catch (_) {}

      try {
        await httpServer?.close(force: true);
      } catch (_) {}

      try {
        await relay?.close();
      } catch (_) {}

      if (relay == null) {
        try {
          upstreamSocket?.destroy();
        } catch (_) {}
      }

      try {
        serverProcess?.kill(ProcessSignal.sigterm);
      } catch (_) {}

      try {
        serverProcess?.kill(ProcessSignal.sigkill);
      } catch (_) {}

      await stdoutSub?.cancel();
      await stderrSub?.cancel();

      await _runAdb(
        deviceId,
        ['forward', '--remove', 'tcp:$localPort'],
        transportId: transportId,
        allowFailure: true,
      );

      await errors.close();
    }

    final nativeDirect =
        Platform.isMacOS &&
        preferredRenderer == DevicePreviewRendererKind.nativeDirect;

    try {
      await _ensureDeviceAvailable(deviceId, transportId);

      await _runAdb(deviceId, [
        'push',
        '--sync',
        localJarPath,
        _scrcpyDevicePath,
      ], transportId: transportId);

      await _runAdb(deviceId, [
        'forward',
        'tcp:$localPort',
        'localabstract:$socketName',
      ], transportId: transportId);

      final serverArgs = [
        ..._adbTargetArgs(deviceId, transportId),
        'shell',
        'CLASSPATH=$_scrcpyDevicePath',
        'app_process',
        '/',
        'com.genymobile.scrcpy.Server',
        _scrcpyVersion,
        'scid=$scidHex',
        'log_level=debug',
        'tunnel_forward=true',
        'audio=false',
        'control=true',
        'clipboard_autosync=false',
        'cleanup=false',
        'raw_stream=true',
        if (nativeDirect) 'send_dummy_byte=true',
        'video_codec=h264',
        if (videoEncoder != null && videoEncoder.isNotEmpty)
          'video_encoder=$videoEncoder',
        'max_size=${Platform.isMacOS ? profile.maxSize : 720}',
        'video_bit_rate=${Platform.isMacOS ? profile.videoBitRate : 4000000}',
        'max_fps=${Platform.isMacOS ? profile.maxFps : 60}',
      ];

      _debugLog('Starting scrcpy-server: $adbPath ${serverArgs.join(' ')}');
      _debugLog(
        'scrcpy startup renderer=$preferredRenderer rawStream=true control=true '
        'port=$localPort socket=$socketName scidHex=$scidHex '
        'profile=${profile.label}/${profile.maxSize}/${profile.videoBitRate}/${profile.maxFps} '
        'encoder=${videoEncoder ?? 'device-default'} '
        'displayRotation=${displayRotation ?? 0}',
      );

      serverProcess = await Process.start(
        adbPath,
        serverArgs,
        environment: _adbEnvironment,
      );

      stdoutSub = serverProcess.stdout
          .transform(SystemEncoding().decoder)
          .listen(serverLogs.write);

      stderrSub = serverProcess.stderr
          .transform(SystemEncoding().decoder)
          .listen(serverLogs.write);

      unawaited(
        serverProcess.exitCode.then((exitCode) {
          if (!stopped && !errors.isClosed) {
            final details = serverLogs.toString().trim();
            errors.add(
              details.isEmpty
                  ? 'scrcpy-server exited with code $exitCode.'
                  : details,
            );
          }
        }),
      );
    } catch (e) {
      await cleanup();
      throw ProcessException(adbPath, ['scrcpy preview'], e.toString());
    }

    try {
      if (nativeDirect) {
        return DevicePreviewStreamSession._(
          uri: null,
          backendName:
              'scrcpy-native/${profile.label}${_scrcpyEncoderBackendSuffix(videoEncoder)}',
          preferredRenderer: preferredRenderer,
          aspectRatio: frameAspectRatio,
          videoWidth: streamSize?.width,
          videoHeight: streamSize?.height,
          adbInputScreenSize: displayScreenSize ?? screenSize,
          nativeStreamHost: InternetAddress.loopbackIPv4.address,
          nativeStreamPort: localPort,
          errors: errors.stream,
          controlHost: InternetAddress.loopbackIPv4.address,
          controlPort: localPort,

          // scrcpy video+control accepts input only for the current video size.
          controlInputWidth: streamSize?.width,
          controlInputHeight: streamSize?.height,

          stop: cleanup,
        );
      }

      upstreamSocket = await _connectForwardedSocket(
        localPort,
        serverProcess,
        serverLogs,
        preferredRenderer: preferredRenderer,
        socketName: socketName,
      );

      controlClient = await _ScrcpyControlClient.connect(
        InternetAddress.loopbackIPv4.address,
        localPort,
      );

      relay = await _BufferedSocketRelay.bootstrap(
        upstreamSocket,
        minBytes: 4,
        timeout: const Duration(seconds: 5),
        onBootstrapFailure: () {
          final details = serverLogs.toString().trim();
          if (details.isNotEmpty) {
            return 'scrcpy socket closed before first video packet. '
                'renderer=$preferredRenderer rawStream=true '
                'socket=$socketName port=$localPort logs=$details';
          }

          return 'scrcpy socket closed before first video packet. '
              'renderer=$preferredRenderer rawStream=true '
              'socket=$socketName port=$localPort';
        },
      );

      httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var servedRequest = false;

      unawaited(
        httpServer
            .forEach((request) async {
              try {
                if (request.uri.path != '/preview.h264') {
                  request.response.statusCode = HttpStatus.notFound;
                  await request.response.close();
                  return;
                }

                if (servedRequest) {
                  request.response.statusCode = HttpStatus.conflict;
                  await request.response.close();
                  return;
                }

                servedRequest = true;

                request.response.headers
                  ..set(HttpHeaders.contentTypeHeader, 'video/h264')
                  ..set(
                    HttpHeaders.cacheControlHeader,
                    'no-store, no-cache, must-revalidate',
                  )
                  ..set('X-Accel-Buffering', 'no');

                request.response.bufferOutput = false;
                await relay!.pipeTo(request.response);
              } catch (e) {
                try {
                  await request.response.close();
                } catch (_) {}

                if (!stopped && !errors.isClosed) {
                  errors.add('scrcpy player preview failed: $e');
                }
              }
            })
            .catchError((Object e) {
              if (!stopped && !errors.isClosed) {
                errors.add('scrcpy player server failed: $e');
              }
            }),
      );

      return DevicePreviewStreamSession._(
        uri: Uri.parse(
          'http://${httpServer.address.address}:${httpServer.port}/preview.h264',
        ),
        backendName:
            'scrcpy-player/${profile.label}${_scrcpyEncoderBackendSuffix(videoEncoder)}',
        preferredRenderer: preferredRenderer,
        aspectRatio: frameAspectRatio,
        videoWidth: streamSize?.width,
        videoHeight: streamSize?.height,
        adbInputScreenSize: displayScreenSize ?? screenSize,
        nativeStreamHost: null,
        nativeStreamPort: null,
        errors: errors.stream,
        controlHost: InternetAddress.loopbackIPv4.address,
        controlPort: localPort,
        controlClient: controlClient,

        // scrcpy video+control accepts input only for the current video size.
        controlInputWidth: streamSize?.width,
        controlInputHeight: streamSize?.height,

        stop: cleanup,
      );
    } catch (e) {
      await cleanup();
      throw ProcessException(adbPath, [
        'scrcpy preview',
      ], 'scrcpy bootstrap failed: $e${_serverLogDetails(serverLogs)}');
    }
  }

  Future<_ScrcpyControlHandle> _startScrcpyControlOnly(
    String deviceId, {
    int? transportId,
  }) async {
    final adbPath = _adbPath;
    final localJarPath = await _ensureScrcpyServerAsset();
    final localPort = await _reserveTcpPort();
    final scid = Random().nextInt(0x7fffffff);
    final scidHex = scid.toRadixString(16).padLeft(8, '0');
    final socketName = 'scrcpy_control_$scidHex';
    final serverLogs = StringBuffer();

    Process? serverProcess;
    StreamSubscription<String>? stdoutSub;
    StreamSubscription<String>? stderrSub;
    _ScrcpyControlClient? controlClient;
    var stopped = false;

    Future<void> cleanup() async {
      stopped = true;

      try {
        await controlClient?.close();
      } catch (_) {}

      try {
        serverProcess?.kill(ProcessSignal.sigterm);
      } catch (_) {}

      try {
        serverProcess?.kill(ProcessSignal.sigkill);
      } catch (_) {}

      await stdoutSub?.cancel();
      await stderrSub?.cancel();

      await _runAdb(
        deviceId,
        ['forward', '--remove', 'tcp:$localPort'],
        transportId: transportId,
        allowFailure: true,
      );
    }

    try {
      await _ensureDeviceAvailable(deviceId, transportId);

      await _runAdb(deviceId, [
        'push',
        '--sync',
        localJarPath,
        _scrcpyDevicePath,
      ], transportId: transportId);

      await _runAdb(deviceId, [
        'forward',
        'tcp:$localPort',
        'localabstract:$socketName',
      ], transportId: transportId);

      final serverArgs = [
        ..._adbTargetArgs(deviceId, transportId),
        'shell',
        'CLASSPATH=$_scrcpyDevicePath',
        'app_process',
        '/',
        'com.genymobile.scrcpy.Server',
        _scrcpyVersion,
        'scid=$scidHex',
        'log_level=debug',
        'tunnel_forward=true',
        'video=false',
        'audio=false',
        'control=true',
        'clipboard_autosync=false',
        'cleanup=false',
      ];

      _debugLog(
        'Starting control-only scrcpy-server: $adbPath ${serverArgs.join(' ')}',
      );

      serverProcess = await Process.start(
        adbPath,
        serverArgs,
        environment: _adbEnvironment,
      );

      stdoutSub = serverProcess.stdout
          .transform(SystemEncoding().decoder)
          .listen(serverLogs.write);

      stderrSub = serverProcess.stderr
          .transform(SystemEncoding().decoder)
          .listen(serverLogs.write);

      unawaited(
        serverProcess.exitCode.then((exitCode) {
          if (!stopped) {
            _debugLog(
              'control-only scrcpy-server exited with code $exitCode'
              '${_serverLogDetails(serverLogs)}',
            );
          }
        }),
      );

      controlClient = await _connectScrcpyControlClient(
        localPort,
        serverProcess,
        serverLogs,
        socketName: socketName,
      );

      return _ScrcpyControlHandle(
        host: InternetAddress.loopbackIPv4.address,
        port: localPort,
        client: controlClient,
        stop: cleanup,
      );
    } catch (e) {
      await cleanup();
      throw ProcessException(
        adbPath,
        ['scrcpy control preview'],
        'scrcpy control bootstrap failed: $e${_serverLogDetails(serverLogs)}',
      );
    }
  }

  Future<DevicePreviewStreamSession> _startScreenrecordStream(
    String deviceId, {
    int? transportId,
    required DevicePreviewRendererKind preferredRenderer,
    int? displayRotation,
  }) {
    final nativeDirect =
        Platform.isMacOS &&
        preferredRenderer == DevicePreviewRendererKind.nativeDirect;

    if (nativeDirect) {
      return _startNativeScreenrecordStream(
        deviceId,
        transportId: transportId,
        displayRotation: displayRotation,
      );
    }

    return _startHttpScreenrecordStream(
      deviceId,
      transportId: transportId,
      displayRotation: displayRotation,
    );
  }

  Future<DevicePreviewStreamSession> _startNativeScreenrecordStream(
    String deviceId, {
    int? transportId,
    int? displayRotation,
  }) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);

    final controlScreenSize = await _tryReadScreenSize(
      deviceId,
      transportId: transportId,
    );
    final displayScreenSize = _screenSizeForRotation(
      controlScreenSize,
      displayRotation,
    );

    final profiles = await _screenrecordProfiles(
      deviceId,
      transportId: transportId,
      screenSize: displayScreenSize ?? controlScreenSize,
    );

    final primaryProfile = profiles.isEmpty ? null : profiles.first;

    final errors = StreamController<String>.broadcast();
    final activeProcesses = <Process>{};
    final expectedStops = <Process>{};
    final clients = <Socket>{};

    StreamSubscription<Socket>? serverSub;
    _ScrcpyControlHandle? controlHandle;
    var stopped = false;

    Future<void> stopProcess(Process process) async {
      if (!activeProcesses.remove(process)) return;

      expectedStops.add(process);

      try {
        process.kill(ProcessSignal.sigterm);
      } catch (_) {}

      try {
        process.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }

    Future<void> stopClient(Socket client) async {
      if (!clients.remove(client)) return;

      try {
        await client.close();
      } catch (_) {
        try {
          client.destroy();
        } catch (_) {}
      }
    }

    Future<void> stop() async {
      stopped = true;
      await serverSub?.cancel();
      await server.close();

      for (final client in clients.toList()) {
        await stopClient(client);
      }

      for (final process in activeProcesses.toList()) {
        await stopProcess(process);
      }

      await controlHandle?.stop();
      await errors.close();
    }

    Future<void> handleClient(Socket client) async {
      clients.add(client);
      client.setOption(SocketOption.tcpNoDelay, true);

      var clientClosed = false;

      unawaited(
        client.done.whenComplete(() {
          clientClosed = true;
          clients.remove(client);

          for (final process in activeProcesses.toList()) {
            unawaited(stopProcess(process));
          }
        }),
      );

      try {
        client.add(const [0]);
        await client.flush();

        while (!stopped && !clientClosed) {
          var emittedFrameData = false;
          var retryLowerResolution = false;
          String? lastFailure;

          for (final profile in profiles) {
            if (stopped || clientClosed) return;

            for (final process in activeProcesses.toList()) {
              await stopProcess(process);
            }

            final process = await _startScreenrecord(
              deviceId,
              profile,
              transportId: transportId,
            );

            activeProcesses.add(process);

            final stderr = StringBuffer();

            final stderrSub = process.stderr
                .transform(SystemEncoding().decoder)
                .listen(stderr.write);

            final stdoutSub = process.stdout.listen(
              (chunk) {
                emittedFrameData = true;

                try {
                  client.add(chunk);
                } catch (_) {
                  clientClosed = true;
                  unawaited(stopProcess(process));
                }
              },
              onError: (Object e) {
                if (!stopped && !errors.isClosed) {
                  errors.add('screenrecord-native video stream failed: $e');
                }
              },
              cancelOnError: true,
            );

            final exitCode = await process.exitCode;
            activeProcesses.remove(process);

            final wasExpectedStop = expectedStops.remove(process);

            await stdoutSub.cancel();
            await stderrSub.cancel();

            if (stopped || clientClosed || wasExpectedStop) return;

            if (emittedFrameData) {
              _debugLog(
                'ADB screenrecord native chunk ended; restarting. '
                'Android screenrecord is time-limited to about 180 seconds.',
              );
              await Future<void>.delayed(const Duration(milliseconds: 80));
              break;
            }

            lastFailure = stderr.toString().trim();
            retryLowerResolution = exitCode != 0;

            if (!retryLowerResolution) break;
          }

          if (!emittedFrameData) {
            if (!errors.isClosed) {
              errors.add(
                lastFailure == null || lastFailure.isEmpty
                    ? 'ADB screenrecord did not produce a native video stream.'
                    : 'ADB screenrecord failed: $lastFailure',
              );
            }
            return;
          }
        }
      } catch (e) {
        if (!stopped && !errors.isClosed) {
          errors.add('screenrecord-native preview failed: $e');
        }
      } finally {
        await stopClient(client);
      }
    }

    try {
      controlHandle = await _startScrcpyControlOnly(
        deviceId,
        transportId: transportId,
      );
    } catch (e) {
      _debugLog('screenrecord-native control socket unavailable: $e');
    }

    serverSub = server.listen(
      (client) => unawaited(handleClient(client)),
      onError: (Object e) {
        if (!stopped && !errors.isClosed) {
          errors.add('screenrecord-native server failed: $e');
        }
      },
      cancelOnError: false,
    );

    return DevicePreviewStreamSession._(
      uri: null,
      preferredRenderer: DevicePreviewRendererKind.nativeDirect,
      aspectRatio: controlScreenSize == null
          ? null
          : controlScreenSize.width / controlScreenSize.height,
      videoWidth: primaryProfile?.width,
      videoHeight: primaryProfile?.height,
      adbInputScreenSize: displayScreenSize ?? controlScreenSize,
      backendName: controlHandle == null
          ? 'screenrecord-native/limited-180s'
          : 'screenrecord-native/control/limited-180s',
      nativeStreamHost: server.address.address,
      nativeStreamPort: server.port,
      errors: errors.stream,
      controlHost: controlHandle?.host,
      controlPort: controlHandle?.port,
      controlInputWidth: displayScreenSize?.width ?? controlScreenSize?.width,
      controlInputHeight:
          displayScreenSize?.height ?? controlScreenSize?.height,
      forceControlInputSize: true,
      controlClient: controlHandle?.client,
      stop: stop,
    );
  }

  Future<DevicePreviewStreamSession> _startHttpScreenrecordStream(
    String deviceId, {
    int? transportId,
    int? displayRotation,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);

    final inputScreenSize = await _tryReadScreenSize(
      deviceId,
      transportId: transportId,
    );
    final displayScreenSize = _screenSizeForRotation(
      inputScreenSize,
      displayRotation,
    );

    final profiles = await _screenrecordProfiles(
      deviceId,
      transportId: transportId,
      screenSize: displayScreenSize ?? inputScreenSize,
    );

    final primaryProfile = profiles.isEmpty ? null : profiles.first;

    final errors = StreamController<String>.broadcast();
    final activeProcesses = <Process>{};
    final expectedStops = <Process>{};
    var stopped = false;

    Future<void> stopProcess(Process process) async {
      if (!activeProcesses.remove(process)) return;

      expectedStops.add(process);

      try {
        process.kill(ProcessSignal.sigterm);
      } catch (_) {}

      try {
        process.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }

    Future<void> stop() async {
      stopped = true;
      await server.close(force: true);

      for (final process in activeProcesses.toList()) {
        await stopProcess(process);
      }

      await errors.close();
    }

    unawaited(
      server
          .forEach((request) async {
            try {
              if (request.uri.path != '/preview.h264') {
                request.response.statusCode = HttpStatus.notFound;
                await request.response.close();
                return;
              }

              request.response.headers
                ..set(HttpHeaders.contentTypeHeader, 'video/h264')
                ..set(
                  HttpHeaders.cacheControlHeader,
                  'no-store, no-cache, must-revalidate',
                )
                ..set('X-Accel-Buffering', 'no');

              request.response.bufferOutput = false;

              var requestClosed = false;

              unawaited(
                request.response.done.whenComplete(() async {
                  requestClosed = true;

                  for (final process in activeProcesses.toList()) {
                    await stopProcess(process);
                  }
                }),
              );

              while (!stopped && !requestClosed) {
                var emittedFrameData = false;
                var retryLowerResolution = false;
                String? lastFailure;

                for (final profile in profiles) {
                  if (stopped || requestClosed) return;

                  for (final process in activeProcesses.toList()) {
                    await stopProcess(process);
                  }

                  final process = await _startScreenrecord(
                    deviceId,
                    profile,
                    transportId: transportId,
                  );

                  activeProcesses.add(process);

                  final stderr = StringBuffer();

                  final stderrSub = process.stderr
                      .transform(SystemEncoding().decoder)
                      .listen(stderr.write);

                  final stdoutSub = process.stdout.listen(
                    (chunk) {
                      emittedFrameData = true;

                      try {
                        request.response.add(chunk);
                      } catch (_) {
                        requestClosed = true;
                        unawaited(stopProcess(process));
                      }
                    },
                    onError: (Object e) {
                      if (!stopped && !errors.isClosed) {
                        errors.add('Video stream failed: $e');
                      }
                    },
                    cancelOnError: true,
                  );

                  final exitCode = await process.exitCode;
                  activeProcesses.remove(process);

                  final wasExpectedStop = expectedStops.remove(process);

                  await stdoutSub.cancel();
                  await stderrSub.cancel();

                  if (stopped || requestClosed || wasExpectedStop) return;

                  if (emittedFrameData) {
                    _debugLog(
                      'ADB screenrecord chunk ended; restarting. '
                      'Android screenrecord is time-limited to about 180 seconds.',
                    );
                    break;
                  }

                  lastFailure = stderr.toString().trim();
                  retryLowerResolution = exitCode != 0;

                  if (!retryLowerResolution) break;
                }

                if (!emittedFrameData) {
                  if (!errors.isClosed) {
                    errors.add(
                      lastFailure == null || lastFailure.isEmpty
                          ? 'ADB screenrecord did not produce a video stream.'
                          : lastFailure,
                    );
                  }
                  return;
                }
              }

              try {
                await request.response.close();
              } catch (_) {}
            } catch (e) {
              try {
                await request.response.close();
              } catch (_) {}

              if (!stopped && !errors.isClosed) {
                errors.add('Preview stream failed: $e');
              }
            }
          })
          .catchError((Object e) {
            if (!stopped && !errors.isClosed) {
              errors.add('Preview server failed: $e');
            }
          }),
    );

    return DevicePreviewStreamSession._(
      uri: Uri.parse(
        'http://${server.address.address}:${server.port}/preview.h264',
      ),
      preferredRenderer: DevicePreviewRendererKind.streamingPlayer,
      aspectRatio: inputScreenSize == null
          ? null
          : inputScreenSize.width / inputScreenSize.height,
      videoWidth: primaryProfile?.width,
      videoHeight: primaryProfile?.height,
      adbInputScreenSize: displayScreenSize ?? inputScreenSize,
      backendName: 'screenrecord/limited-180s',
      errors: errors.stream,
      controlHost: null,
      controlPort: null,
      stop: stop,
    );
  }

  Future<Uint8List> captureScreen(String deviceId, {int? transportId}) async {
    final adbPath = _adbPath;

    final process = await Process.start(adbPath, [
      ..._adbTargetArgs(deviceId, transportId),
      'exec-out',
      'screencap',
      '-p',
    ], environment: _adbEnvironment);

    final stdoutBytes = await process.stdout.fold<BytesBuilder>(
      BytesBuilder(copy: false),
      (buffer, chunk) => buffer..add(chunk),
    );

    final stderrText = await process.stderr
        .transform(SystemEncoding().decoder)
        .join();

    final exitCode = await process.exitCode;

    if (exitCode != 0) {
      final message = stderrText.trim();

      throw ProcessException(
        adbPath,
        [
          ..._adbTargetArgs(deviceId, transportId),
          'exec-out',
          'screencap',
          '-p',
        ],
        message,
        exitCode,
      );
    }

    final bytes = stdoutBytes.takeBytes();

    if (bytes.isEmpty) {
      throw const FileSystemException('Empty screenshot payload');
    }

    return bytes;
  }

  Future<DeviceScreenSize> readScreenSize(
    String deviceId, {
    int? transportId,
  }) async {
    final output = await _runAdb(deviceId, [
      'shell',
      'wm',
      'size',
    ], transportId: transportId);

    final matches = RegExp(
      r'(?:Physical|Override) size:\s*(\d+)x(\d+)',
    ).allMatches(output);

    if (matches.isEmpty) {
      throw FormatException('Could not parse device screen size: $output');
    }

    final match = matches.last;

    return DeviceScreenSize(
      width: int.parse(match.group(1)!),
      height: int.parse(match.group(2)!),
    );
  }

  Future<int> readDisplayRotation(String deviceId, {int? transportId}) async {
    final displayOutput = await _runAdb(deviceId, [
      'shell',
      'dumpsys',
      'display',
    ], transportId: transportId);
    final displayRotation = DeviceDisplayRotation.fromDumpsysDisplay(
      displayOutput,
    );
    if (displayRotation != null) {
      return displayRotation;
    }

    final windowOutput = await _runAdb(deviceId, [
      'shell',
      'dumpsys',
      'window',
    ], transportId: transportId);
    final windowRotation = DeviceDisplayRotation.fromDumpsysWindow(
      windowOutput,
    );
    if (windowRotation != null) {
      return windowRotation;
    }

    throw FormatException(
      'Could not parse display rotation from dumpsys output.',
    );
  }

  Future<void> wakeDevice(String deviceId, {int? transportId}) async {
    await _runAdb(
      deviceId,
      DevicePowerCommands.wakeUp(),
      transportId: transportId,
      allowFailure: true,
      timeout: const Duration(milliseconds: 1200),
    );
  }

  Future<bool> readAccelerometerRotation(
    String deviceId, {
    int? transportId,
  }) async {
    final output = await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.readAccelerometerRotation(),
      transportId: transportId,
    );

    return DeviceSystemRotationSettings.parseAccelerometerRotation(output);
  }

  Future<void> restoreAccelerometerRotation(
    String deviceId, {
    int? transportId,
    required bool enabled,
  }) async {
    await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.setAccelerometerRotation(enabled),
      transportId: transportId,
    );
  }

  Future<int> readSystemUserRotation(
    String deviceId, {
    int? transportId,
  }) async {
    final output = await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.readSystemUserRotation(),
      transportId: transportId,
    );

    return DeviceSystemRotationSettings.parseUserRotation(output);
  }

  Future<void> restoreSystemUserRotation(
    String deviceId, {
    int? transportId,
    required int rotation,
  }) async {
    await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.setSystemUserRotation(rotation),
      transportId: transportId,
    );
  }

  Future<DeviceUserRotationSetting> readUserRotation(
    String deviceId, {
    int? transportId,
  }) async {
    final output = await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.readUserRotation(),
      transportId: transportId,
    );

    return DeviceUserRotationSetting.parse(output);
  }

  Future<void> lockUserRotation(
    String deviceId, {
    int? transportId,
    required int rotation,
  }) async {
    await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.lockUserRotation(rotation),
      transportId: transportId,
    );
  }

  Future<void> restoreUserRotation(
    String deviceId, {
    int? transportId,
    required DeviceUserRotationSetting setting,
  }) async {
    await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.restoreUserRotation(setting),
      transportId: transportId,
    );
  }

  Future<DeviceFixedToUserRotationSetting> readFixedToUserRotation(
    String deviceId, {
    int? transportId,
  }) async {
    final output = await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.readFixedToUserRotation(),
      transportId: transportId,
    );

    return DeviceFixedToUserRotationSetting.parse(output);
  }

  Future<void> restoreFixedToUserRotation(
    String deviceId, {
    int? transportId,
    required DeviceFixedToUserRotationSetting setting,
  }) async {
    await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.restoreFixedToUserRotation(setting),
      transportId: transportId,
    );
  }

  Future<bool> readIgnoreOrientationRequest(
    String deviceId, {
    int? transportId,
  }) async {
    final output = await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.readIgnoreOrientationRequest(),
      transportId: transportId,
    );

    return DeviceIgnoreOrientationRequestSetting.parse(output);
  }

  Future<void> restoreIgnoreOrientationRequest(
    String deviceId, {
    int? transportId,
    required bool ignore,
  }) async {
    await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.setIgnoreOrientationRequest(ignore),
      transportId: transportId,
    );
  }

  Future<void> resetIgnoreOrientationRequest(
    String deviceId, {
    int? transportId,
  }) async {
    await restoreIgnoreOrientationRequest(
      deviceId,
      transportId: transportId,
      ignore: false,
    );
  }

  Future<void> renewRotationReleaseLease(
    String deviceId, {
    int? transportId,
    String? token,
    Duration ttl = rotationReleaseLeaseTtl,
    DeviceUserRotationSetting? restoreUserRotation,
    DeviceFixedToUserRotationSetting? restoreFixedToUserRotation,
    bool? restoreIgnoreOrientationRequest,
    bool? restoreAccelerometerRotation,
    int? restoreSystemUserRotation,
    bool restartWatchdog = false,
  }) async {
    final leaseToken = token ?? _newRotationReleaseLeaseToken();
    _debugLog('Renewing rotation lease for $deviceId token=$leaseToken.');
    await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.renewRotationReleaseLease(
        token: leaseToken,
        ttl: ttl,
        restoreUserRotation: restoreUserRotation,
        restoreFixedToUserRotation: restoreFixedToUserRotation,
        restoreIgnoreOrientationRequest: restoreIgnoreOrientationRequest,
        restoreAccelerometerRotation: restoreAccelerometerRotation,
        restoreSystemUserRotation: restoreSystemUserRotation,
        restartWatchdog: restartWatchdog,
      ),
      transportId: transportId,
    );
  }

  Future<DeviceRotationReleaseGuard> startRotationReleaseGuard(
    String deviceId, {
    int? transportId,
    required String token,
  }) async {
    final adbPath = _adbPath;
    final process = await Process.start(adbPath, [
      ..._adbTargetArgs(deviceId, transportId),
      ...DeviceRotationWindowManagerCommands.startRotationReleaseGuard(
        token: token,
      ),
    ], environment: _adbEnvironment);

    return DeviceRotationReleaseGuard._(
      process: process,
      deviceId: deviceId,
      transportId: transportId,
      token: token,
    );
  }

  Future<void> clearRotationReleaseLease(
    String deviceId, {
    int? transportId,
  }) async {
    await _runAdb(
      deviceId,
      DeviceRotationWindowManagerCommands.clearRotationReleaseLease(),
      transportId: transportId,
    );
  }

  Future<void> requestUserRotationForPreview(
    String deviceId, {
    int? transportId,
    required int rotation,
    String? releaseToken,
  }) async {
    final store = _DeviceRotationRestoreStore(_paths);
    DeviceRotationRestoreRecord? record;

    try {
      record = await store.read(deviceId);
    } catch (e) {
      _debugLog('Unable to read rotation restore record: $e');
    }

    if (record == null) {
      DeviceUserRotationSetting? userRotation;
      DeviceFixedToUserRotationSetting? fixedToUserRotation;
      bool? ignoreOrientationRequest;
      bool? accelerometerRotation;
      int? systemUserRotation;

      try {
        accelerometerRotation = await readAccelerometerRotation(
          deviceId,
          transportId: transportId,
        );
      } catch (e) {
        _debugLog(
          'Unable to capture accelerometer_rotation before override: $e',
        );
      }

      try {
        systemUserRotation = await readSystemUserRotation(
          deviceId,
          transportId: transportId,
        );
      } catch (e) {
        _debugLog('Unable to capture system user_rotation before override: $e');
      }

      try {
        userRotation = await readUserRotation(
          deviceId,
          transportId: transportId,
        );
      } catch (e) {
        _debugLog('Unable to capture user-rotation before override: $e');
      }

      try {
        fixedToUserRotation = await readFixedToUserRotation(
          deviceId,
          transportId: transportId,
        );
      } catch (e) {
        _debugLog(
          'Unable to capture fixed-to-user-rotation before override: $e',
        );
      }

      try {
        ignoreOrientationRequest = await readIgnoreOrientationRequest(
          deviceId,
          transportId: transportId,
        );
      } catch (e) {
        _debugLog(
          'Unable to capture ignore-orientation-request before override: $e',
        );
      }

      record = DeviceRotationRestoreRecord(
        deviceId: deviceId,
        capturedAt: DateTime.now().toUtc(),
        userRotation: userRotation,
        fixedToUserRotation: fixedToUserRotation,
        ignoreOrientationRequest: ignoreOrientationRequest,
        accelerometerRotation: accelerometerRotation,
        systemUserRotation: systemUserRotation,
      );

      await store.write(record);
      _debugLog(
        'Captured rotation restore state for $deviceId before override.',
      );
    }

    final leaseToken = releaseToken ?? _newRotationReleaseLeaseToken();
    await renewRotationReleaseLease(
      deviceId,
      transportId: transportId,
      token: leaseToken,
      restoreUserRotation: record.userRotation,
      restoreFixedToUserRotation: record.fixedToUserRotation,
      restoreIgnoreOrientationRequest: record.ignoreOrientationRequest,
      restoreAccelerometerRotation: record.accelerometerRotation,
      restoreSystemUserRotation: record.systemUserRotation,
      restartWatchdog: true,
    );

    try {
      _debugLog(
        'Applying rotation override for $deviceId rotation=$rotation '
        'token=$leaseToken.',
      );
      final overrideCommands =
          DeviceRotationWindowManagerCommands.requestUserRotationOverride(
            rotation,
          );
      for (final args in overrideCommands) {
        final isCoreUserRotationLock =
            args.length >= 5 &&
            args[0] == 'shell' &&
            args[1] == 'wm' &&
            args[2] == 'user-rotation' &&
            args[3] == 'lock';
        final isRequiredSettingsWrite =
            args.length >= 5 &&
            args[0] == 'shell' &&
            args[1] == 'settings' &&
            args[2] == 'put';
        final isRequired = isCoreUserRotationLock || isRequiredSettingsWrite;
        try {
          await _runAdb(deviceId, args, transportId: transportId);
        } catch (e) {
          if (isRequired) {
            rethrow;
          }
          _debugLog('Optional rotation override command failed $args: $e');
        }
      }

      await renewRotationReleaseLease(
        deviceId,
        transportId: transportId,
        token: leaseToken,
        restoreUserRotation: record.userRotation,
        restoreFixedToUserRotation: record.fixedToUserRotation,
        restoreIgnoreOrientationRequest: record.ignoreOrientationRequest,
        restoreAccelerometerRotation: record.accelerometerRotation,
        restoreSystemUserRotation: record.systemUserRotation,
      );
    } catch (e) {
      _debugLog(
        'Unable to apply rotation override; releasing partial state: $e',
      );
      await releaseRotationRequest(deviceId, transportId: transportId);
      rethrow;
    }
  }

  Future<bool> releaseRotationRequest(
    String deviceId, {
    int? transportId,
  }) async {
    final store = _DeviceRotationRestoreStore(_paths);
    DeviceRotationRestoreRecord? record;
    try {
      record = await store.read(deviceId);
    } catch (e) {
      _debugLog('Unable to read rotation restore record before release: $e');
    }

    _debugLog('Releasing rotation override for $deviceId.');
    var attemptedRelease = false;
    for (final args
        in DeviceRotationWindowManagerCommands.restoreRotationRequest(
          userRotation: record?.userRotation,
          fixedToUserRotation: record?.fixedToUserRotation,
          ignoreOrientationRequest: record?.ignoreOrientationRequest,
          systemUserRotation: record?.systemUserRotation,
          accelerometerRotation: record?.accelerometerRotation,
        )) {
      try {
        await _runAdb(deviceId, args, transportId: transportId);
        attemptedRelease = true;
      } catch (e) {
        if (!_isAdbDeviceNotFoundError(e)) {
          attemptedRelease = true;
        }
        _debugLog('Unable to run rotation release command $args: $e');
      }
    }
    try {
      await clearRotationReleaseLease(deviceId, transportId: transportId);
    } catch (e) {
      _debugLog('Unable to clear rotation release lease: $e');
    }
    if (attemptedRelease) {
      try {
        await store.delete(deviceId);
      } catch (e) {
        _debugLog('Unable to delete rotation restore record: $e');
      }
    }

    return attemptedRelease;
  }

  Future<bool> hasPendingRotationRestoreRecord(String deviceId) async {
    final store = _DeviceRotationRestoreStore(_paths);
    try {
      return await store.read(deviceId) != null;
    } catch (e) {
      _debugLog('Unable to inspect rotation restore record: $e');
      return true;
    }
  }

  Future<bool> repairPendingRotationOverride(
    String deviceId, {
    int? transportId,
  }) async {
    if (!await hasPendingRotationRestoreRecord(deviceId)) {
      return false;
    }
    return releaseRotationRequest(deviceId, transportId: transportId);
  }

  Future<DeviceScreenSize?> _tryReadScreenSize(
    String deviceId, {
    int? transportId,
  }) async {
    try {
      final size = await readScreenSize(deviceId, transportId: transportId);

      if (size.width <= 0 || size.height <= 0) {
        return null;
      }

      return size;
    } catch (e) {
      _debugLog('Unable to read device size for preview geometry: $e');
      return null;
    }
  }

  DeviceScreenSize? _screenSizeForRotation(
    DeviceScreenSize? screenSize,
    int? displayRotation,
  ) {
    if (screenSize == null) {
      return null;
    }

    final rotation = (displayRotation ?? 0) % 4;
    final normalizedRotation = rotation < 0 ? rotation + 4 : rotation;
    if (!normalizedRotation.isOdd) {
      return screenSize;
    }

    return DeviceScreenSize(width: screenSize.height, height: screenSize.width);
  }

  DeviceScreenSize _scaledVideoSize(
    DeviceScreenSize screenSize, {
    required int maxLongSide,
  }) {
    final width = max(screenSize.width, 1);
    final height = max(screenSize.height, 1);
    final longSide = max(width, height);

    if (longSide <= maxLongSide) {
      return DeviceScreenSize(width: width, height: height);
    }

    final scale = maxLongSide / longSide;

    return DeviceScreenSize(
      width: _evenDimension(max(2, (width * scale).round())),
      height: _evenDimension(max(2, (height * scale).round())),
    );
  }

  int _evenDimension(int value) => max(2, value.isEven ? value : value - 1);

  Future<List<_ScreenrecordProfile>> _screenrecordProfiles(
    String deviceId, {
    int? transportId,
    DeviceScreenSize? screenSize,
  }) async {
    try {
      final size =
          screenSize ??
          await readScreenSize(deviceId, transportId: transportId);
      final profiles = <_ScreenrecordProfile>[];

      for (final shortSide in const [720, 540]) {
        profiles.add(
          _ScreenrecordProfile.fromScreenSize(
            size,
            shortSide: shortSide,
            bitRate: shortSide >= 720 ? '4000000' : '2500000',
          ),
        );
      }

      return _dedupeScreenrecordProfiles(profiles);
    } catch (e) {
      _debugLog('Unable to read device size for screenrecord profile: $e');
      return _fallbackScreenrecordProfiles;
    }
  }

  List<_ScreenrecordProfile> _dedupeScreenrecordProfiles(
    List<_ScreenrecordProfile> profiles,
  ) {
    final seen = <String>{};

    return [
      for (final profile in profiles)
        if (seen.add(profile.size)) profile,
    ];
  }

  Future<void> inputTap(
    String deviceId, {
    int? transportId,
    DeviceScreenSize? screenSize,
    required double normalizedX,
    required double normalizedY,
  }) async {
    final size =
        screenSize ?? await readScreenSize(deviceId, transportId: transportId);
    final point = _normalizedInputPoint(size, normalizedX, normalizedY);

    await _runAdb(deviceId, [
      'shell',
      'input',
      'tap',
      '${point.x}',
      '${point.y}',
    ], transportId: transportId);
  }

  Future<void> inputLongPress(
    String deviceId, {
    int? transportId,
    DeviceScreenSize? screenSize,
    required double normalizedX,
    required double normalizedY,
    required Duration duration,
  }) async {
    final size =
        screenSize ?? await readScreenSize(deviceId, transportId: transportId);
    final point = _normalizedInputPoint(size, normalizedX, normalizedY);
    final durationMs = duration.inMilliseconds.clamp(650, 5000).toInt();

    await _runAdb(deviceId, [
      'shell',
      'input',
      'swipe',
      '${point.x}',
      '${point.y}',
      '${point.x}',
      '${point.y}',
      '$durationMs',
    ], transportId: transportId);
  }

  Future<void> inputSwipe(
    String deviceId, {
    int? transportId,
    DeviceScreenSize? screenSize,
    required double startNormalizedX,
    required double startNormalizedY,
    required double endNormalizedX,
    required double endNormalizedY,
    required Duration duration,
  }) async {
    final size =
        screenSize ?? await readScreenSize(deviceId, transportId: transportId);
    final start = _normalizedInputPoint(
      size,
      startNormalizedX,
      startNormalizedY,
    );
    final end = _normalizedInputPoint(size, endNormalizedX, endNormalizedY);
    final durationMs = duration.inMilliseconds.clamp(60, 1000).toInt();

    await _runAdb(deviceId, [
      'shell',
      'input',
      'swipe',
      '${start.x}',
      '${start.y}',
      '${end.x}',
      '${end.y}',
      '$durationMs',
    ], transportId: transportId);
  }

  Future<Process> _startScreenrecord(
    String deviceId,
    _ScreenrecordProfile profile, {
    int? transportId,
  }) {
    final adbPath = _adbPath;

    return Process.start(adbPath, [
      ..._adbTargetArgs(deviceId, transportId),
      'exec-out',
      'screenrecord',
      '--output-format=h264',
      '--time-limit',
      '180',
      '--bit-rate',
      profile.bitRate,
      '--size',
      profile.size,
      '-',
    ], environment: _adbEnvironment);
  }

  ({int x, int y}) _normalizedInputPoint(
    DeviceScreenSize size,
    double normalizedX,
    double normalizedY,
  ) {
    final width = max(size.width, 1);
    final height = max(size.height, 1);

    final x = (normalizedX.clamp(0.0, 1.0) * (width - 1))
        .round()
        .clamp(0, width - 1)
        .toInt();

    final y = (normalizedY.clamp(0.0, 1.0) * (height - 1))
        .round()
        .clamp(0, height - 1)
        .toInt();

    return (x: x, y: y);
  }

  Future<String> _ensureScrcpyServerAsset() async {
    final dir = Directory(p.join(_paths.base, 'runtime', 'scrcpy'));
    await dir.create(recursive: true);

    final file = File(p.join(dir.path, 'scrcpy-server-v$_scrcpyVersion.jar'));

    if (await file.exists()) {
      await _validateScrcpyServerAsset(file);
      return file.path;
    }

    final data = await rootBundle.load(_scrcpyAssetPath);
    await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    await _validateScrcpyServerAsset(file);

    return file.path;
  }

  Future<int> _reserveTcpPort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();

    return port;
  }

  Future<Socket> _connectForwardedSocket(
    int port,
    Process process,
    StringBuffer serverLogs, {
    required DevicePreviewRendererKind preferredRenderer,
    required String socketName,
  }) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    Object? lastError;

    while (DateTime.now().isBefore(deadline)) {
      final exitCode = await _peekExitCode(process);

      if (exitCode != null) {
        final details = serverLogs.toString().trim();

        throw ProcessException(
          'scrcpy-server',
          const [],
          details.isEmpty
              ? 'scrcpy-server exited with code $exitCode before first video packet. '
                    'renderer=$preferredRenderer socket=$socketName port=$port'
              : 'scrcpy-server exited with code $exitCode before first video packet. '
                    'renderer=$preferredRenderer socket=$socketName port=$port\n'
                    '[server]\n$details',
          exitCode,
        );
      }

      try {
        return await Socket.connect(
          InternetAddress.loopbackIPv4,
          port,
          timeout: const Duration(milliseconds: 250),
        );
      } catch (e) {
        lastError = e;
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    }

    throw TimeoutException(
      'Timed out connecting to scrcpy-server socket. '
      'renderer=$preferredRenderer socket=$socketName port=$port '
      'lastError=$lastError${_serverLogDetails(serverLogs)}',
    );
  }

  Future<_ScrcpyControlClient> _connectScrcpyControlClient(
    int port,
    Process process,
    StringBuffer serverLogs, {
    required String socketName,
  }) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    Object? lastError;

    while (DateTime.now().isBefore(deadline)) {
      final exitCode = await _peekExitCode(process);

      if (exitCode != null) {
        final details = serverLogs.toString().trim();

        throw ProcessException(
          'scrcpy-server',
          const [],
          details.isEmpty
              ? 'control-only scrcpy-server exited with code $exitCode before control connection. '
                    'socket=$socketName port=$port'
              : 'control-only scrcpy-server exited with code $exitCode before control connection. '
                    'socket=$socketName port=$port\n'
                    '[server]\n$details',
          exitCode,
        );
      }

      try {
        return await _ScrcpyControlClient.connect(
          InternetAddress.loopbackIPv4.address,
          port,
          timeout: const Duration(milliseconds: 250),
        );
      } catch (e) {
        lastError = e;
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    }

    throw TimeoutException(
      'Timed out connecting to control-only scrcpy-server socket. '
      'socket=$socketName port=$port lastError=$lastError'
      '${_serverLogDetails(serverLogs)}',
    );
  }

  Future<void> _ensureDeviceAvailable(String deviceId, int? transportId) async {
    try {
      final state = (await _runAdb(deviceId, [
        'get-state',
      ], transportId: transportId)).trim();

      if (state != 'device') {
        throw StateError('Device not found or disconnected.');
      }
    } catch (e) {
      if (_isAdbDeviceNotFoundError(e)) {
        throw StateError('Device not found or disconnected.');
      }

      rethrow;
    }
  }

  Future<int?> _peekExitCode(Process process) async {
    try {
      return await process.exitCode.timeout(Duration.zero);
    } on TimeoutException {
      return null;
    }
  }

  Future<String> _runAdb(
    String deviceId,
    List<String> args, {
    int? transportId,
    bool allowFailure = false,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final adbPath = _adbPath;

    final process = await Process.start(adbPath, [
      ..._adbTargetArgs(deviceId, transportId),
      ...args,
    ], environment: _adbEnvironment);

    final stdoutFuture = process.stdout
        .transform(SystemEncoding().decoder)
        .join();
    final stderrFuture = process.stderr
        .transform(SystemEncoding().decoder)
        .join();

    final exitCode = await process.exitCode.timeout(
      timeout,
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );

    final stdout = await stdoutFuture;
    final stderr = await stderrFuture;

    if (exitCode != 0 && !allowFailure) {
      throw ProcessException(
        adbPath,
        [..._adbTargetArgs(deviceId, transportId), ...args],
        stderr.trim(),
        exitCode,
      );
    }

    return stdout;
  }

  Future<void> _validateScrcpyServerAsset(File file) async {
    final size = await file.length();

    if (size <= 0) {
      throw FileSystemException('scrcpy-server asset is empty.', file.path);
    }

    if (size < 16 * 1024) {
      throw FileSystemException(
        'scrcpy-server asset looks truncated ($size bytes).',
        file.path,
      );
    }
  }

  List<String> _adbTargetArgs(String deviceId, int? transportId) {
    if (transportId != null) {
      return ['-t', '$transportId'];
    }

    return ['-s', deviceId];
  }

  String get _adbPath =>
      File(_paths.adbBin).existsSync() ? _paths.adbBin : 'adb';

  Map<String, String> get _adbEnvironment => _paths.adbEnvironment;

  String _serverLogDetails(StringBuffer logs) {
    final details = logs.toString().trim();

    if (details.isEmpty) {
      return '';
    }

    return '\n[server]\n$details';
  }

  String _scrcpyEncoderBackendSuffix(String? videoEncoder) {
    if (videoEncoder == null || videoEncoder.isEmpty) {
      return '';
    }
    return '/encoder:$videoEncoder';
  }

  bool _isAdbDeviceNotFoundError(Object error) {
    final message = error.toString().toLowerCase();

    return message.contains('device not found') ||
        message.contains('no device with transport id') ||
        message.contains('no devices/emulators found') ||
        message.contains('device offline') ||
        message.contains('more than one device/emulator');
  }

  void _debugLog(String message) {
    developer.log(message, name: 'DevicePreviewService');
  }

  String _newRotationReleaseLeaseToken() {
    final random = _rotationLeaseRandom.nextInt(1 << 32).toRadixString(16);
    return '${DateTime.now().microsecondsSinceEpoch}-$random';
  }
}

class _DeviceRotationRestoreStore {
  _DeviceRotationRestoreStore(this._paths);

  final PlatformPaths _paths;

  Future<DeviceRotationRestoreRecord?> read(String deviceId) async {
    final file = _fileForDeviceId(deviceId);
    if (!await file.exists()) {
      return null;
    }

    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) {
      throw const FormatException('Invalid rotation restore record JSON.');
    }

    return DeviceRotationRestoreRecord.fromJson(
      Map<String, Object?>.from(decoded),
    );
  }

  Future<void> write(DeviceRotationRestoreRecord record) async {
    await _directory.create(recursive: true);
    final file = _fileForDeviceId(record.deviceId);
    await file.writeAsString('${jsonEncode(record.toJson())}\n', flush: true);
  }

  Future<void> delete(String deviceId) async {
    final file = _fileForDeviceId(deviceId);
    try {
      await file.delete();
    } on FileSystemException catch (e) {
      if (e.osError?.errorCode != 2) {
        rethrow;
      }
    }
  }

  Directory get _directory =>
      Directory(p.join(_paths.runtime, 'rotation_overrides'));

  File _fileForDeviceId(String deviceId) {
    return File(
      p.join(
        _directory.path,
        DeviceRotationRestoreRecord.fileNameForDeviceId(deviceId),
      ),
    );
  }
}

class _ScreenrecordProfile {
  const _ScreenrecordProfile({
    required this.width,
    required this.height,
    required this.bitRate,
  });

  factory _ScreenrecordProfile.fromScreenSize(
    DeviceScreenSize screenSize, {
    required int shortSide,
    required String bitRate,
  }) {
    final screenWidth = max(screenSize.width, 1);
    final screenHeight = max(screenSize.height, 1);
    final portrait = screenHeight >= screenWidth;
    final short = min(screenWidth, screenHeight);
    final long = max(screenWidth, screenHeight);
    final targetShort = min(shortSide, short);
    final targetLong = max(2, (targetShort * long / short).round());
    final width = portrait ? targetShort : targetLong;
    final height = portrait ? targetLong : targetShort;

    return _ScreenrecordProfile(
      width: _evenDimension(width),
      height: _evenDimension(height),
      bitRate: bitRate,
    );
  }

  final int width;
  final int height;
  final String bitRate;

  String get size => '${width}x$height';

  static int _evenDimension(int value) =>
      max(2, value.isEven ? value : value - 1);
}

class _ScrcpyControlHandle {
  const _ScrcpyControlHandle({
    required this.host,
    required this.port,
    required this.client,
    required Future<void> Function() stop,
  }) : _stop = stop;

  final String host;
  final int port;
  final _ScrcpyControlClient client;
  final Future<void> Function() _stop;

  Future<void> stop() => _stop();
}

class _BufferedSocketRelay {
  _BufferedSocketRelay._(
    this._socket,
    this._subscription,
    List<int> initialBytes,
  ) : _buffer = BytesBuilder(copy: false)..add(initialBytes);

  final Socket _socket;
  final StreamSubscription<Uint8List> _subscription;
  final BytesBuilder _buffer;
  bool _piped = false;

  static Future<_BufferedSocketRelay> bootstrap(
    Socket socket, {
    required int minBytes,
    required Duration timeout,
    required String Function() onBootstrapFailure,
  }) async {
    final buffer = BytesBuilder(copy: false);
    final completer = Completer<_BufferedSocketRelay>();

    late final StreamSubscription<Uint8List> subscription;
    Timer? timer;

    void completeError(Object error, [StackTrace? stackTrace]) {
      if (completer.isCompleted) return;

      timer?.cancel();
      completer.completeError(error, stackTrace);
    }

    subscription = socket.listen(
      (chunk) {
        buffer.add(chunk);

        if (buffer.length >= minBytes && !completer.isCompleted) {
          subscription.pause();
          timer?.cancel();

          completer.complete(
            _BufferedSocketRelay._(socket, subscription, buffer.takeBytes()),
          );
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        completeError(
          StateError('Bootstrap failed before first packets: $error'),
          stackTrace,
        );
      },
      onDone: () {
        completeError(StateError(onBootstrapFailure()));
      },
      cancelOnError: true,
    );

    timer = Timer(timeout, () {
      completeError(
        TimeoutException(
          'Timed out waiting for the first video packets from scrcpy-server.',
        ),
      );
    });

    return completer.future;
  }

  Future<void> pipeTo(IOSink sink) async {
    if (_piped) {
      throw StateError('Preview stream has already been consumed.');
    }

    _piped = true;

    final pendingBytes = _buffer.takeBytes();

    if (pendingBytes.isNotEmpty) {
      sink.add(pendingBytes);
    }

    final completer = Completer<void>();

    _subscription
      ..onData((chunk) {
        try {
          sink.add(chunk);
        } catch (_) {
          _socket.destroy();
        }
      })
      ..onError((Object error, StackTrace stackTrace) {
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      })
      ..onDone(() {
        if (!completer.isCompleted) {
          completer.complete();
        }
      })
      ..resume();

    try {
      await completer.future;
    } finally {
      try {
        await sink.flush();
      } catch (_) {}

      try {
        await sink.close();
      } catch (_) {}
    }
  }

  Future<void> close() async {
    try {
      await _subscription.cancel();
    } catch (_) {}

    try {
      _socket.destroy();
    } catch (_) {}
  }
}
