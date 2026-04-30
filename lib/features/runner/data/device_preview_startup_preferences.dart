import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/utils/platform_utils.dart';
import 'device_preview_service.dart';

class DevicePreviewStartupPreference {
  const DevicePreviewStartupPreference({
    required this.profile,
    this.videoEncoder,
    this.forceScreenrecord = false,
  });

  final DevicePreviewQualityProfile profile;
  final String? videoEncoder;
  final bool forceScreenrecord;

  Map<String, Object?> toJson() {
    return {
      'profile': profile.name,
      'videoEncoder': videoEncoder,
      'forceScreenrecord': forceScreenrecord,
    };
  }

  static DevicePreviewStartupPreference? fromJson(Object? value) {
    if (value is! Map) {
      return null;
    }

    final profileName = value['profile'] as String?;
    DevicePreviewQualityProfile? profile;
    for (final candidate in DevicePreviewQualityProfile.values) {
      if (candidate.name == profileName) {
        profile = candidate;
        break;
      }
    }
    if (profile == null) {
      return null;
    }

    final rawVideoEncoder = value['videoEncoder'];
    return DevicePreviewStartupPreference(
      profile: profile,
      videoEncoder: rawVideoEncoder is String && rawVideoEncoder.isNotEmpty
          ? rawVideoEncoder
          : null,
      forceScreenrecord: value['forceScreenrecord'] == true,
    );
  }
}

class DevicePreviewStartupPreferences {
  DevicePreviewStartupPreferences(PlatformPaths paths)
    : this.directory(Directory(p.join(paths.runtime, 'preview_startup')));

  DevicePreviewStartupPreferences.directory(this._directory);

  final Directory _directory;

  Future<DevicePreviewStartupPreference?> read(String deviceId) async {
    try {
      final file = _fileForDeviceId(deviceId);
      if (!await file.exists()) {
        return null;
      }

      final decoded = jsonDecode(await file.readAsString());
      return DevicePreviewStartupPreference.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(
    String deviceId,
    DevicePreviewStartupPreference preference,
  ) async {
    await _directory.create(recursive: true);
    final file = _fileForDeviceId(deviceId);
    await file.writeAsString(jsonEncode(preference.toJson()), flush: true);
  }

  File _fileForDeviceId(String deviceId) {
    final encoded = base64Url.encode(utf8.encode(deviceId)).replaceAll('=', '');
    return File(p.join(_directory.path, '$encoded.json'));
  }
}
