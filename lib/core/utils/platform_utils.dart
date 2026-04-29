import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class PlatformPaths {
  PlatformPaths._(this._base);

  static PlatformPaths? _instance;

  static PlatformPaths get instance {
    final value = _instance;
    if (value == null) {
      throw StateError('PlatformPaths.init() must be called before use.');
    }
    return value;
  }

  static Future<void> init() async {
    final dir = await getApplicationSupportDirectory();
    _instance = PlatformPaths._(dir.path);
  }

  final String _base;

  String get base => _base;
  String get runtime => p.join(_base, 'runtime');
  String get logs => p.join(_base, 'logs');

  String get androidSdk {
    final candidates = <String?>[
      Platform.environment['ANDROID_HOME'],
      Platform.environment['ANDROID_SDK_ROOT'],
    ];
    for (final candidate in candidates) {
      if (candidate != null && candidate.trim().isNotEmpty) {
        return candidate.trim();
      }
    }
    return '';
  }

  String get adbBin {
    final sdk = androidSdk;
    if (sdk.isNotEmpty) {
      final candidate = Platform.isWindows
          ? p.join(sdk, 'platform-tools', 'adb.exe')
          : p.join(sdk, 'platform-tools', 'adb');
      if (File(candidate).existsSync()) {
        return candidate;
      }
    }
    return Platform.isWindows ? 'adb.exe' : 'adb';
  }

  Map<String, String> get adbEnvironment {
    final environment = <String, String>{...Platform.environment};
    final sdk = androidSdk;
    if (sdk.isEmpty) {
      return environment;
    }

    environment['ANDROID_HOME'] = sdk;
    environment['ANDROID_SDK_ROOT'] = sdk;
    final platformTools = p.join(sdk, 'platform-tools');
    final currentPath = environment['PATH'];
    environment['PATH'] = currentPath == null || currentPath.isEmpty
        ? platformTools
        : '$platformTools${Platform.isWindows ? ';' : ':'}$currentPath';
    return environment;
  }

  Future<void> ensureDirectories() async {
    for (final dir in [base, runtime, logs]) {
      await Directory(dir).create(recursive: true);
    }
  }
}
