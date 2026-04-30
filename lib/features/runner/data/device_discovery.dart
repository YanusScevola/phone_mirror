import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../core/utils/platform_utils.dart';
import '../domain/connected_device.dart';

class DeviceDiscovery {
  const DeviceDiscovery(this._paths);

  final PlatformPaths _paths;

  Future<List<ConnectedDevice>> listDevices() async {
    final adbPath = File(_paths.adbBin).existsSync() ? _paths.adbBin : 'adb';
    final result = await Process.run(adbPath, [
      'devices',
      '-l',
    ], environment: _paths.adbEnvironment);

    if (result.exitCode != 0) {
      final message = (result.stderr as String).trim();
      throw ProcessException(
        adbPath,
        ['devices', '-l'],
        message,
        result.exitCode,
      );
    }

    final lines = (result.stdout as String)
        .split('\n')
        .map((line) => line.trim())
        .where(
          (line) =>
              line.isNotEmpty && !line.startsWith('List of devices attached'),
        )
        .toList();

    return lines.map(_parseDevice).whereType<ConnectedDevice>().toList();
  }

  Stream<void> watchDeviceChanges({
    Duration restartDelay = const Duration(seconds: 1),
  }) async* {
    final adbPath = File(_paths.adbBin).existsSync() ? _paths.adbBin : 'adb';

    while (true) {
      Process? process;
      StreamSubscription<String>? stderrSub;
      final stderr = StringBuffer();
      try {
        process = await Process.start(adbPath, [
          'track-devices',
        ], environment: _paths.adbEnvironment);
        stderrSub = process.stderr
            .transform(SystemEncoding().decoder)
            .listen(stderr.write);
        yield null;

        await for (final _
            in process.stdout
                .transform(SystemEncoding().decoder)
                .transform(const LineSplitter())) {
          yield null;
        }

        final exitCode = await process.exitCode;
        if (exitCode != 0) {
          throw ProcessException(
            adbPath,
            const ['track-devices'],
            stderr.toString().trim(),
            exitCode,
          );
        }
      } catch (_) {
        yield null;
      } finally {
        process?.kill(ProcessSignal.sigterm);
        await stderrSub?.cancel();
      }

      await Future<void>.delayed(restartDelay);
    }
  }

  ConnectedDevice? _parseDevice(String line) {
    final parts = line.split(RegExp(r'\s+'));
    if (parts.length < 2) return null;

    final id = parts.first;
    final status = _parseStatus(parts[1]);
    final metadata = parts.skip(2);
    String? model;
    String? deviceCode;
    String? product;
    int? transportId;
    var isEmulator = id.startsWith('emulator-');

    for (final part in metadata) {
      if (part.startsWith('model:')) {
        model = part.substring('model:'.length).replaceAll('_', ' ');
      } else if (part.startsWith('device:')) {
        deviceCode = part.substring('device:'.length).replaceAll('_', ' ');
      } else if (part.startsWith('product:')) {
        product = part.substring('product:'.length).replaceAll('_', ' ');
      } else if (part.startsWith('transport_id:')) {
        transportId = int.tryParse(part.substring('transport_id:'.length));
      }
    }

    final name = _firstNonEmpty([model, deviceCode, product, id]);
    return ConnectedDevice(
      id: id,
      name: name,
      status: status,
      transportId: transportId,
      isEmulator: isEmulator,
    );
  }

  DeviceConnectionStatus _parseStatus(String value) => switch (value) {
    'device' => DeviceConnectionStatus.available,
    'offline' => DeviceConnectionStatus.offline,
    'unauthorized' => DeviceConnectionStatus.unauthorized,
    _ => DeviceConnectionStatus.unknown,
  };

  String _firstNonEmpty(List<String?> values) {
    for (final value in values) {
      if (value != null && value.trim().isNotEmpty) return value.trim();
    }
    return 'Unknown device';
  }
}
