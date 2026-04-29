enum DeviceConnectionStatus { available, offline, unauthorized, unknown }

class ConnectedDevice {
  const ConnectedDevice({
    required this.id,
    required this.name,
    required this.status,
    this.transportId,
    this.isEmulator = false,
  });

  final String id;
  final String name;
  final DeviceConnectionStatus status;
  final int? transportId;
  final bool isEmulator;

  bool get isAvailable => status == DeviceConnectionStatus.available;

  String get statusLabel => switch (status) {
    DeviceConnectionStatus.available => 'device',
    DeviceConnectionStatus.offline => 'offline',
    DeviceConnectionStatus.unauthorized => 'unauthorized',
    DeviceConnectionStatus.unknown => 'unknown',
  };
}
