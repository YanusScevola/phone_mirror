import 'dart:io';
import 'dart:async';

import 'package:flutter/services.dart';

class NativeMirrorStats {
  const NativeMirrorStats({
    required this.backend,
    required this.packetFps,
    required this.displayFps,
    required this.throughputMbps,
    required this.receivedPackets,
    required this.decodedFrames,
    required this.presentedFrames,
    required this.droppedPackets,
    required this.pendingDecodeFrames,
    required this.width,
    required this.height,
    this.lastError,
  });

  final String backend;
  final double packetFps;
  final double displayFps;
  final double throughputMbps;
  final int receivedPackets;
  final int decodedFrames;
  final int presentedFrames;
  final int droppedPackets;
  final int pendingDecodeFrames;
  final int width;
  final int height;
  final String? lastError;

  factory NativeMirrorStats.fromMap(Map<Object?, Object?> map) {
    double readDouble(String key) => (map[key] as num?)?.toDouble() ?? 0;
    int readInt(String key) => (map[key] as num?)?.toInt() ?? 0;

    return NativeMirrorStats(
      backend: map['backend'] as String? ?? 'native',
      packetFps: readDouble('packetFps'),
      displayFps: readDouble('displayFps'),
      throughputMbps: readDouble('throughputMbps'),
      receivedPackets: readInt('receivedPackets'),
      decodedFrames: readInt('decodedFrames'),
      presentedFrames: readInt('presentedFrames'),
      droppedPackets: readInt('droppedPackets'),
      pendingDecodeFrames: readInt('pendingDecodeFrames'),
      width: readInt('width'),
      height: readInt('height'),
      lastError: map['lastError'] as String?,
    );
  }
}

class NativeMirrorPointerEvent {
  const NativeMirrorPointerEvent({
    required this.phase,
    required this.normalizedX,
    required this.normalizedY,
    required this.videoWidth,
    required this.videoHeight,
    this.inputWidth = 0,
    this.inputHeight = 0,
    this.hScroll = 0,
    this.vScroll = 0,
  });

  final String phase;
  final double normalizedX;
  final double normalizedY;

  final int videoWidth;
  final int videoHeight;

  final int inputWidth;
  final int inputHeight;

  final double hScroll;
  final double vScroll;

  factory NativeMirrorPointerEvent.fromMap(Map<Object?, Object?> map) {
    int readInt(String key) => (map[key] as num?)?.toInt() ?? 0;
    double readDouble(String key) => (map[key] as num?)?.toDouble() ?? 0;

    final inputWidth = readInt('inputWidth');
    final inputHeight = readInt('inputHeight');

    final videoWidth = readInt('videoWidth');
    final videoHeight = readInt('videoHeight');

    final targetInputWidth = inputWidth > 0 ? inputWidth : videoWidth;
    final targetInputHeight = inputHeight > 0 ? inputHeight : videoHeight;

    final rawX = readDouble('x');
    final rawY = readDouble('y');

    double normalize(double value) {
      if (!value.isFinite) return 0.0;
      return value.clamp(0.0, 1.0).toDouble();
    }

    return NativeMirrorPointerEvent(
      phase: map['phase'] as String? ?? 'cancel',
      normalizedX: normalize(rawX),
      normalizedY: normalize(rawY),
      videoWidth: videoWidth > 0 ? videoWidth : targetInputWidth,
      videoHeight: videoHeight > 0 ? videoHeight : targetInputHeight,
      inputWidth: targetInputWidth,
      inputHeight: targetInputHeight,
      hScroll: readDouble('hScroll'),
      vScroll: readDouble('vScroll'),
    );
  }
}

class NativeMirrorVideoConnection {
  const NativeMirrorVideoConnection({required this.host, required this.port});

  final String host;
  final int port;

  factory NativeMirrorVideoConnection.fromMap(Map<Object?, Object?> map) {
    return NativeMirrorVideoConnection(
      host: map['host'] as String? ?? '',
      port: (map['port'] as num?)?.toInt() ?? 0,
    );
  }
}

class NativeMirrorController {
  static const _channel = MethodChannel('phone_mirror/native_mirror');
  static const _callbacksChannel = MethodChannel(
    'phone_mirror/native_mirror_callbacks',
  );
  static const platformViewType = 'phone_mirror/native_mirror_view';
  static final StreamController<NativeMirrorVideoConnection>
  _nativePreviewVideoConnectedController =
      StreamController<NativeMirrorVideoConnection>.broadcast();
  static final StreamController<NativeMirrorPointerEvent>
  _previewPointerController =
      StreamController<NativeMirrorPointerEvent>.broadcast();
  static bool _callbacksInitialized = false;

  static bool get isSupported => Platform.isMacOS;

  static Stream<NativeMirrorVideoConnection> get nativePreviewVideoConnected {
    _ensureCallbacksInitialized();
    return _nativePreviewVideoConnectedController.stream;
  }

  static Stream<NativeMirrorPointerEvent> get previewPointerEvents {
    _ensureCallbacksInitialized();
    return _previewPointerController.stream;
  }

  static void _ensureCallbacksInitialized() {
    if (_callbacksInitialized) return;
    _callbacksInitialized = true;
    _callbacksChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'nativePreviewVideoConnected':
          final args = call.arguments;
          if (args is Map<Object?, Object?>) {
            _nativePreviewVideoConnectedController.add(
              NativeMirrorVideoConnection.fromMap(args),
            );
          }
          return;
        case 'previewPointer':
          final args = call.arguments;
          if (args is Map<Object?, Object?>) {
            _previewPointerController.add(
              NativeMirrorPointerEvent.fromMap(args),
            );
          }
          return;
      }
    });
  }

  Future<NativeMirrorStats> getStats(int viewId) async {
    return _getStats({'viewId': viewId});
  }

  Future<int> startTexture({
    required String host,
    required int port,
    required String backendName,
    required bool rawStream,
    required int videoWidth,
    required int videoHeight,
  }) async {
    final textureId = await _channel.invokeMethod<int>('startTexture', {
      'host': host,
      'port': port,
      'backendName': backendName,
      'rawStream': rawStream,
      'videoWidth': videoWidth,
      'videoHeight': videoHeight,
    });
    if (textureId == null) {
      throw PlatformException(
        code: 'texture_unavailable',
        message: 'Native mirror texture could not be created',
      );
    }
    return textureId;
  }

  Future<void> stopTexture(int textureId) async {
    await _channel.invokeMethod<void>('stopTexture', {'textureId': textureId});
  }

  Future<NativeMirrorStats> getTextureStats(int textureId) async {
    return _getStats({'textureId': textureId});
  }

  Future<NativeMirrorStats> _getStats(Map<String, Object?> arguments) async {
    final stats = await _channel.invokeMethod<Map<Object?, Object?>>(
      'getStats',
      arguments,
    );
    if (stats == null) {
      throw PlatformException(
        code: 'stats_unavailable',
        message: 'Native mirror stats are unavailable',
      );
    }
    return NativeMirrorStats.fromMap(stats);
  }
}
