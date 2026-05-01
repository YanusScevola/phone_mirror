import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/platform_utils.dart';
import '../../runner/data/device_discovery.dart';
import '../../runner/data/device_preview_service.dart';
import '../../runner/data/device_preview_startup_preferences.dart';
import '../../runner/data/native_mirror_controller.dart';
import '../../runner/domain/connected_device.dart';

const _unset = Object();

enum DevicePreviewMode {
  idle,
  starting,
  streaming,
  fallbackScreenshot,
  unavailable,
}

enum _PreviewPointerTransport { controlSocket, adbInput }

int previewRotationAfterForcedDeviceRequest({
  required int targetRotation,
  int? observedRotation,
}) {
  final normalizedTarget = DevicePreviewDisplayRotation.fromTurns(
    DevicePreviewDisplayRotation.turnsFromRotation(targetRotation),
  );
  final normalizedObserved = observedRotation == null
      ? null
      : DevicePreviewDisplayRotation.fromTurns(
          DevicePreviewDisplayRotation.turnsFromRotation(observedRotation),
        );

  return normalizedObserved == normalizedTarget
      ? normalizedObserved!
      : normalizedTarget;
}

class PhoneMirrorState {
  const PhoneMirrorState({
    this.devices = const [],
    this.selectedDeviceId,
    this.isRefreshingDevices = false,
    this.deviceError,
    this.devicePreviewMode = DevicePreviewMode.idle,
    this.devicePreviewStreamUrl,
    this.devicePreviewNativeHost,
    this.devicePreviewNativePort,
    this.devicePreviewBackendName,
    this.devicePreviewRenderer,
    this.devicePreviewAspectRatio,
    this.devicePreviewVideoWidth,
    this.devicePreviewVideoHeight,
    this.selectedDevicePreviewBytes,
    this.isRefreshingDevicePreview = false,
    this.devicePreviewError,
    this.devicePreviewUpdatedAt,
    this.devicePreviewRetryAttempt = 0,
    this.rotationTurns = 0,
    this.manualRotationLockActive = false,
    this.isRotationRequestInFlight = false,
  });

  final List<ConnectedDevice> devices;
  final String? selectedDeviceId;
  final bool isRefreshingDevices;
  final String? deviceError;
  final DevicePreviewMode devicePreviewMode;
  final String? devicePreviewStreamUrl;
  final String? devicePreviewNativeHost;
  final int? devicePreviewNativePort;
  final String? devicePreviewBackendName;
  final DevicePreviewRendererKind? devicePreviewRenderer;
  final double? devicePreviewAspectRatio;
  final int? devicePreviewVideoWidth;
  final int? devicePreviewVideoHeight;
  final Uint8List? selectedDevicePreviewBytes;
  final bool isRefreshingDevicePreview;
  final String? devicePreviewError;
  final DateTime? devicePreviewUpdatedAt;
  final int devicePreviewRetryAttempt;
  final double rotationTurns;
  final bool manualRotationLockActive;
  final bool isRotationRequestInFlight;

  ConnectedDevice? get selectedDevice {
    final id = selectedDeviceId;
    if (id == null) return null;
    for (final device in devices) {
      if (device.id == id) return device;
    }
    return null;
  }

  bool get hasStartupBridgeFrame {
    return selectedDevicePreviewBytes != null &&
        (devicePreviewMode == DevicePreviewMode.starting ||
            devicePreviewMode == DevicePreviewMode.streaming);
  }

  bool get isMirrorPreviewActive {
    return switch (devicePreviewMode) {
      DevicePreviewMode.starting ||
      DevicePreviewMode.streaming ||
      DevicePreviewMode.fallbackScreenshot => true,
      DevicePreviewMode.idle || DevicePreviewMode.unavailable => false,
    };
  }

  bool get shouldSyncPreviewRotationFromDevice => !manualRotationLockActive;

  bool shouldPreservePreviewRotationOverride(
    String deviceId, {
    int? transportId,
  }) {
    if (!isMirrorPreviewActive) {
      return false;
    }
    final device = selectedDevice;
    if (device == null || !device.isAvailable || device.id != deviceId) {
      return false;
    }
    final selectedTransportId = device.transportId;
    if (selectedTransportId == null || transportId == null) {
      return true;
    }
    return selectedTransportId == transportId;
  }

  bool swapsPreviewAxesForDisplayRotation(int rotation) {
    final normalizedRotation = DevicePreviewDisplayRotation.fromTurns(
      DevicePreviewDisplayRotation.turnsFromRotation(rotation),
    );
    final currentRotation = DevicePreviewDisplayRotation.fromTurns(
      rotationTurns,
    );
    return currentRotation.isOdd != normalizedRotation.isOdd;
  }

  PhoneMirrorState copyWithDisplayRotation(int rotation) {
    final normalizedRotation = DevicePreviewDisplayRotation.fromTurns(
      DevicePreviewDisplayRotation.turnsFromRotation(rotation),
    );
    final swapsAxes = swapsPreviewAxesForDisplayRotation(normalizedRotation);
    final previousVideoWidth = devicePreviewVideoWidth;
    final previousVideoHeight = devicePreviewVideoHeight;

    return copyWith(
      rotationTurns: DevicePreviewDisplayRotation.turnsFromRotation(
        normalizedRotation,
      ),
      devicePreviewVideoWidth: swapsAxes ? previousVideoHeight : _unset,
      devicePreviewVideoHeight: swapsAxes ? previousVideoWidth : _unset,
    );
  }

  PhoneMirrorState copyWith({
    List<ConnectedDevice>? devices,
    Object? selectedDeviceId = _unset,
    bool? isRefreshingDevices,
    Object? deviceError = _unset,
    DevicePreviewMode? devicePreviewMode,
    Object? devicePreviewStreamUrl = _unset,
    Object? devicePreviewNativeHost = _unset,
    Object? devicePreviewNativePort = _unset,
    Object? devicePreviewBackendName = _unset,
    Object? devicePreviewRenderer = _unset,
    Object? devicePreviewAspectRatio = _unset,
    Object? devicePreviewVideoWidth = _unset,
    Object? devicePreviewVideoHeight = _unset,
    Object? selectedDevicePreviewBytes = _unset,
    bool? isRefreshingDevicePreview,
    Object? devicePreviewError = _unset,
    Object? devicePreviewUpdatedAt = _unset,
    int? devicePreviewRetryAttempt,
    double? rotationTurns,
    bool? manualRotationLockActive,
    bool? isRotationRequestInFlight,
  }) {
    return PhoneMirrorState(
      devices: devices ?? this.devices,
      selectedDeviceId: identical(selectedDeviceId, _unset)
          ? this.selectedDeviceId
          : selectedDeviceId as String?,
      isRefreshingDevices: isRefreshingDevices ?? this.isRefreshingDevices,
      deviceError: identical(deviceError, _unset)
          ? this.deviceError
          : deviceError as String?,
      devicePreviewMode: devicePreviewMode ?? this.devicePreviewMode,
      devicePreviewStreamUrl: identical(devicePreviewStreamUrl, _unset)
          ? this.devicePreviewStreamUrl
          : devicePreviewStreamUrl as String?,
      devicePreviewNativeHost: identical(devicePreviewNativeHost, _unset)
          ? this.devicePreviewNativeHost
          : devicePreviewNativeHost as String?,
      devicePreviewNativePort: identical(devicePreviewNativePort, _unset)
          ? this.devicePreviewNativePort
          : devicePreviewNativePort as int?,
      devicePreviewBackendName: identical(devicePreviewBackendName, _unset)
          ? this.devicePreviewBackendName
          : devicePreviewBackendName as String?,
      devicePreviewRenderer: identical(devicePreviewRenderer, _unset)
          ? this.devicePreviewRenderer
          : devicePreviewRenderer as DevicePreviewRendererKind?,
      devicePreviewAspectRatio: identical(devicePreviewAspectRatio, _unset)
          ? this.devicePreviewAspectRatio
          : devicePreviewAspectRatio as double?,
      devicePreviewVideoWidth: identical(devicePreviewVideoWidth, _unset)
          ? this.devicePreviewVideoWidth
          : devicePreviewVideoWidth as int?,
      devicePreviewVideoHeight: identical(devicePreviewVideoHeight, _unset)
          ? this.devicePreviewVideoHeight
          : devicePreviewVideoHeight as int?,
      selectedDevicePreviewBytes: identical(selectedDevicePreviewBytes, _unset)
          ? this.selectedDevicePreviewBytes
          : selectedDevicePreviewBytes as Uint8List?,
      isRefreshingDevicePreview:
          isRefreshingDevicePreview ?? this.isRefreshingDevicePreview,
      devicePreviewError: identical(devicePreviewError, _unset)
          ? this.devicePreviewError
          : devicePreviewError as String?,
      devicePreviewUpdatedAt: identical(devicePreviewUpdatedAt, _unset)
          ? this.devicePreviewUpdatedAt
          : devicePreviewUpdatedAt as DateTime?,
      devicePreviewRetryAttempt:
          devicePreviewRetryAttempt ?? this.devicePreviewRetryAttempt,
      rotationTurns: rotationTurns ?? this.rotationTurns,
      manualRotationLockActive:
          manualRotationLockActive ?? this.manualRotationLockActive,
      isRotationRequestInFlight:
          isRotationRequestInFlight ?? this.isRotationRequestInFlight,
    );
  }
}

class PhoneMirrorController extends StateNotifier<PhoneMirrorState> {
  PhoneMirrorController() : super(const PhoneMirrorState()) {
    _startDeviceDiscovery();
    _displayRotationPoller = Timer.periodic(
      _displayRotationPollInterval,
      (_) => unawaited(_pollDisplayRotation()),
    );
    if (NativeMirrorController.isSupported) {
      _nativePreviewVideoConnectedSub = NativeMirrorController
          .nativePreviewVideoConnected
          .listen((event) {
            unawaited(
              ensurePreviewControlConnected(
                host: event.host,
                port: event.port,
              ).catchError((Object e, StackTrace st) {
                if (!_isBenignPreviewSocketError(e)) {
                  developer.log(
                    'Unable to warm preview control socket.',
                    name: 'PhoneMirrorController',
                    error: e,
                    stackTrace: st,
                  );
                }
              }),
            );
          });
      _nativePreviewPointerSub = NativeMirrorController.previewPointerEvents
          .listen((event) {
            final inputWidth = event.inputWidth > 0
                ? event.inputWidth
                : event.videoWidth;
            final inputHeight = event.inputHeight > 0
                ? event.inputHeight
                : event.videoHeight;
            if (event.phase == 'scroll') {
              unawaited(
                handlePreviewScroll(
                  normalizedX: event.normalizedX,
                  normalizedY: event.normalizedY,
                  hScroll: event.hScroll,
                  vScroll: event.vScroll,
                  videoWidth: inputWidth,
                  videoHeight: inputHeight,
                ),
              );
              return;
            }
            final phase = _nativePointerPhase(event.phase);
            if (phase == null) return;
            unawaited(
              handlePreviewPointer(
                phase: phase,
                normalizedX: event.normalizedX,
                normalizedY: event.normalizedY,
                videoWidth: inputWidth,
                videoHeight: inputHeight,
              ),
            );
          });
    }
  }

  PlatformPaths get _paths => PlatformPaths.instance;

  Timer? _devicePoller;
  Timer? _deviceRefreshDebounce;
  Timer? _screenshotPreviewTimer;
  Timer? _previewRetryTimer;
  Timer? _displayRotationPoller;
  Timer? _rotationLeaseRenewalTimer;
  StreamSubscription<void>? _deviceChangeSub;
  StreamSubscription<NativeMirrorVideoConnection>?
  _nativePreviewVideoConnectedSub;
  StreamSubscription<NativeMirrorPointerEvent>? _nativePreviewPointerSub;
  StreamSubscription<String>? _previewStreamErrorSub;
  DevicePreviewStreamSession? _previewStreamSession;
  int _previewSessionId = 0;
  bool _isDisposed = false;
  bool _isCapturingPreview = false;
  String? _previewDeviceId;
  int? _previewDeviceTransportId;
  String? _lastWakeDeviceId;
  DateTime? _lastWakeAt;
  final Set<String> _softwareScrcpyPreferredDeviceIds = <String>{};
  final Set<String> _screenrecordPreferredDeviceIds = <String>{};
  DevicePreviewQualityProfile _previewQualityProfile =
      _coldStartPreviewQualityProfile;
  DateTime? _lastPreviewProfileChangeAt;
  Future<void> _previewPointerQueue = Future<void>.value();
  Future<void> _deviceRotationQueue = Future<void>.value();
  bool _isPollingDisplayRotation = false;
  String? _rotationOverrideDeviceId;
  int? _rotationOverrideTransportId;
  int? _rotationOverrideTargetRotation;
  DeviceRotationReleaseGuard? _rotationReleaseGuard;
  String? _rotationReleaseToken;
  String? _rotationSessionReleaseToken;
  int _rotationOverrideGeneration = 0;
  int _rotationSyncGeneration = 0;
  bool _isRotationRequestInFlight = false;
  DeviceScreenSize? _previewAdbInputScreenSize;
  String? _previewAdbInputDeviceId;
  int? _previewAdbInputTransportId;
  _PreviewPointerTransport? _previewPointerTransport;
  DateTime? _adbPointerDownAt;
  DateTime? _pendingAdbScrollStartedAt;
  DateTime? _lastWheelTouchMoveAt;
  Timer? _wheelTouchEndTimer;
  Timer? _adbScrollTimer;
  double? _adbPointerDownX;
  double? _adbPointerDownY;
  double? _adbPointerLastX;
  double? _adbPointerLastY;
  double? _wheelTouchX;
  double? _wheelTouchY;
  double? _wheelTouchAnchorX;
  double? _wheelTouchAnchorY;
  DevicePreviewStreamSession? _wheelTouchSession;
  int? _wheelTouchVideoWidth;
  int? _wheelTouchVideoHeight;
  double? _pendingAdbScrollX;
  double? _pendingAdbScrollY;
  double _pendingAdbScrollH = 0;
  double _pendingAdbScrollV = 0;

  static const _adbLongPressThreshold = Duration(milliseconds: 500);
  static const _adbDragSwipeThreshold = 0.012;
  static const _wheelTouchStep = 0.018;
  static const _wheelTouchMaxOffset = 0.32;
  static const _wheelTouchMinMoveInterval = Duration(milliseconds: 12);
  static const _wheelTouchEndDelay = Duration(milliseconds: 80);
  static const _adbScrollDebounce = Duration(milliseconds: 90);
  static const _rotationLeaseRenewInterval = Duration(seconds: 2);
  static const _fastDevicePollInterval = Duration(milliseconds: 300);
  static const _stableDevicePollInterval = Duration(seconds: 5);
  static const _deviceRefreshDebounceDelay = Duration(milliseconds: 80);
  static const _deviceWakePrimeWait = Duration(milliseconds: 250);
  static const _deviceWakeMinInterval = Duration(milliseconds: 700);
  static const _displayRotationPollInterval = Duration(milliseconds: 600);
  static const _coldStartPreviewQualityProfile =
      DevicePreviewQualityProfile.fast;
  static const _scrcpyRecoveryPlan = ScrcpyEncoderRecoveryPlan();

  DevicePreviewRendererKind get _defaultPreviewRenderer => Platform.isMacOS
      ? DevicePreviewRendererKind.nativeDirect
      : DevicePreviewRendererKind.streamingPlayer;

  DevicePreviewStartupPreferences get _previewStartupPreferences =>
      DevicePreviewStartupPreferences(_paths);

  void _startDeviceDiscovery() {
    unawaited(refreshDevices());
    _deviceChangeSub = DeviceDiscovery(_paths).watchDeviceChanges().listen((_) {
      _scheduleDeviceRefresh(_deviceRefreshDebounceDelay);
    });
    _scheduleDevicePolling(_fastDevicePollInterval);
  }

  void _scheduleDeviceRefresh(Duration delay) {
    if (_isDisposed) return;
    _deviceRefreshDebounce?.cancel();
    _deviceRefreshDebounce = Timer(delay, () {
      if (_isDisposed) return;
      _deviceRefreshDebounce = null;
      unawaited(refreshDevices());
    });
  }

  void _scheduleDevicePolling(Duration delay) {
    if (_isDisposed) return;
    _devicePoller?.cancel();
    _devicePoller = Timer(delay, () async {
      await refreshDevices();
      if (_isDisposed) return;
      final hasAvailableDevice = state.selectedDevice?.isAvailable ?? false;
      _scheduleDevicePolling(
        hasAvailableDevice
            ? _stableDevicePollInterval
            : _fastDevicePollInterval,
      );
    });
  }

  Future<void> refreshDevices({bool syncPreview = true}) async {
    if (_isDisposed || state.isRefreshingDevices) return;

    state = state.copyWith(isRefreshingDevices: true, deviceError: null);
    try {
      final previousSelectedDeviceId = state.selectedDeviceId;
      final previousSelectedDeviceTransportId =
          state.selectedDevice?.transportId;
      final devices = await DeviceDiscovery(_paths).listDevices();
      final selectedDeviceId = _resolveSelectedDeviceId(devices);
      final selectedDeviceTransportId = _transportIdFor(
        devices,
        selectedDeviceId,
      );
      final selectedDeviceAvailable = _isDeviceAvailable(
        devices,
        selectedDeviceId,
        selectedDeviceTransportId,
      );
      final selectedDeviceChanged =
          selectedDeviceId != previousSelectedDeviceId ||
          selectedDeviceTransportId != previousSelectedDeviceTransportId;
      final startupPreference =
          selectedDeviceChanged && selectedDeviceId != null
          ? await _previewStartupPreferences.read(selectedDeviceId)
          : null;
      if (_isDisposed) return;
      if (selectedDeviceChanged) {
        _applyPreviewStartupPreference(selectedDeviceId, startupPreference);
        _lastPreviewProfileChangeAt = null;
        _clearPreviewAdbInputScreenSize();
      }
      state = state.copyWith(
        devices: devices,
        selectedDeviceId: selectedDeviceId,
        isRefreshingDevices: false,
        deviceError: null,
        devicePreviewStreamUrl: !selectedDeviceChanged
            ? state.devicePreviewStreamUrl
            : null,
        devicePreviewNativeHost: !selectedDeviceChanged
            ? state.devicePreviewNativeHost
            : null,
        devicePreviewNativePort: !selectedDeviceChanged
            ? state.devicePreviewNativePort
            : null,
        devicePreviewBackendName: !selectedDeviceChanged
            ? state.devicePreviewBackendName
            : null,
        devicePreviewRenderer: !selectedDeviceChanged
            ? state.devicePreviewRenderer
            : null,
        devicePreviewAspectRatio: !selectedDeviceChanged
            ? state.devicePreviewAspectRatio
            : null,
        devicePreviewVideoWidth: !selectedDeviceChanged
            ? state.devicePreviewVideoWidth
            : null,
        devicePreviewVideoHeight: !selectedDeviceChanged
            ? state.devicePreviewVideoHeight
            : null,
        devicePreviewMode: selectedDeviceId == null
            ? DevicePreviewMode.idle
            : !selectedDeviceChanged
            ? state.devicePreviewMode
            : DevicePreviewMode.starting,
        selectedDevicePreviewBytes: !selectedDeviceChanged
            ? state.selectedDevicePreviewBytes
            : null,
        devicePreviewError: !selectedDeviceChanged
            ? state.devicePreviewError
            : null,
        devicePreviewUpdatedAt: !selectedDeviceChanged
            ? state.devicePreviewUpdatedAt
            : null,
        devicePreviewRetryAttempt: !selectedDeviceChanged
            ? state.devicePreviewRetryAttempt
            : 0,
        manualRotationLockActive:
            !selectedDeviceChanged &&
            selectedDeviceAvailable &&
            state.manualRotationLockActive,
        isRotationRequestInFlight:
            !selectedDeviceChanged &&
            selectedDeviceAvailable &&
            state.isRotationRequestInFlight,
      );
      if (selectedDeviceChanged && previousSelectedDeviceId != null) {
        unawaited(
          _releaseRotationOverrideForDevice(
            previousSelectedDeviceId,
            transportId: previousSelectedDeviceTransportId,
          ),
        );
      }
      unawaited(_repairPendingRotationOverrides(devices));
      if (syncPreview) {
        _syncPreviewPolling();
      }
    } catch (e) {
      if (_isDisposed) return;
      _cancelPreviewRetry();
      unawaited(_releaseActiveRotationOverride());
      state = state.copyWith(
        devices: const [],
        isRefreshingDevices: false,
        deviceError: 'ADB unavailable: $e',
        devicePreviewMode: state.selectedDeviceId == null
            ? DevicePreviewMode.idle
            : DevicePreviewMode.unavailable,
        devicePreviewStreamUrl: null,
        devicePreviewNativeHost: null,
        devicePreviewNativePort: null,
        devicePreviewBackendName: null,
        devicePreviewRenderer: null,
        devicePreviewAspectRatio: null,
        devicePreviewVideoWidth: null,
        devicePreviewVideoHeight: null,
        selectedDevicePreviewBytes: null,
        isRefreshingDevicePreview: false,
        devicePreviewError: state.selectedDeviceId == null
            ? null
            : 'Device not found or disconnected',
        devicePreviewUpdatedAt: null,
        devicePreviewRetryAttempt: 0,
        manualRotationLockActive: false,
        isRotationRequestInFlight: false,
      );
      if (syncPreview) {
        _syncPreviewPolling();
      }
    }
  }

  void _retryPreview() {
    _cancelPreviewRetry();
    final device = state.selectedDevice;
    if (device == null || !device.isAvailable) {
      unawaited(refreshDevices());
      unawaited(_releaseActiveRotationOverride());
      state = state.copyWith(
        devicePreviewMode: DevicePreviewMode.unavailable,
        devicePreviewStreamUrl: null,
        devicePreviewNativeHost: null,
        devicePreviewNativePort: null,
        devicePreviewBackendName: null,
        devicePreviewRenderer: null,
        devicePreviewAspectRatio: null,
        devicePreviewVideoWidth: null,
        devicePreviewVideoHeight: null,
        selectedDevicePreviewBytes: null,
        isRefreshingDevicePreview: false,
        devicePreviewError: 'Device not found or disconnected',
        manualRotationLockActive: false,
        isRotationRequestInFlight: false,
      );
      return;
    }
    state = state.copyWith(
      devicePreviewMode: DevicePreviewMode.idle,
      devicePreviewError: null,
      devicePreviewRetryAttempt: 0,
    );
    _startPreviewSession(device);
  }

  void rotateLeft() {
    _rotatePreviewAndDevice(-0.25);
  }

  void rotateRight() {
    _rotatePreviewAndDevice(0.25);
  }

  void _rotatePreviewAndDevice(double deltaTurns) {
    if (_isRotationRequestInFlight) {
      return;
    }
    final device = state.selectedDevice;
    if (device != null && device.isAvailable) {
      final syncGeneration = ++_rotationSyncGeneration;
      _setRotationRequestInFlight(true);
      unawaited(
        _rotateDeviceFromObservedRotation(device, deltaTurns, syncGeneration),
      );
      return;
    }

    final targetRotation = DevicePreviewDisplayRotation.fromTurns(
      state.rotationTurns + deltaTurns,
    );
    final shouldRestartPreview = _shouldRestartPreviewAfterAxisChange(
      swapsAxes: state.swapsPreviewAxesForDisplayRotation(targetRotation),
      device: device,
    );

    _applyPreviewDisplayRotation(targetRotation, device: device);
    if (shouldRestartPreview && device != null) {
      _beginAxisChangingPreviewRestart(device);
    }
  }

  Future<void> _rotateDeviceFromObservedRotation(
    ConnectedDevice device,
    double deltaTurns,
    int syncGeneration,
  ) async {
    var currentRotation = DevicePreviewDisplayRotation.fromTurns(
      state.rotationTurns,
    );
    try {
      currentRotation = await DevicePreviewService(
        _paths,
      ).readDisplayRotation(device.id, transportId: device.transportId);
    } catch (e, st) {
      _logDeviceRotationFailure(e, st);
    }

    if (_isRotationSyncStale(syncGeneration, _previewSessionId, device)) {
      _setRotationRequestInFlight(false);
      return;
    }

    final targetRotation = DevicePreviewDisplayRotation.fromTurns(
      DevicePreviewDisplayRotation.turnsFromRotation(currentRotation) +
          deltaTurns,
    );
    _setManualRotationLockActive(true);
    final shouldRestartPreview = _shouldRestartPreviewAfterAxisChange(
      swapsAxes: state.swapsPreviewAxesForDisplayRotation(targetRotation),
      device: device,
    );

    _applyPreviewDisplayRotation(targetRotation, device: device);
    final sessionId = shouldRestartPreview
        ? _beginAxisChangingPreviewRestart(device)
        : _previewSessionId;

    await _syncDeviceRotationAndRefreshPreview(
      sessionId,
      device,
      targetRotation,
      syncGeneration,
      restartPreviewAfterRotation: shouldRestartPreview,
    );
  }

  Future<void> ensurePreviewControlConnected({String? host, int? port}) async {
    final session = _previewStreamSession;
    if (session == null || !_shouldUsePreviewControl(session)) {
      return;
    }
    await session.ensureControlConnected(host: host, port: port);
  }

  void requestLowerLatencyPreviewProfile() {
    final device = state.selectedDevice;
    final nextProfile = _previewQualityProfile.fasterProfile;
    if (device == null || !device.isAvailable || nextProfile == null) return;
    if (state.devicePreviewBackendName?.startsWith('screenrecord') ?? false) {
      return;
    }

    final lastChangeAt = _lastPreviewProfileChangeAt;
    if (lastChangeAt != null &&
        DateTime.now().difference(lastChangeAt) < const Duration(seconds: 8)) {
      return;
    }

    _previewQualityProfile = nextProfile;
    _lastPreviewProfileChangeAt = DateTime.now();
    unawaited(
      _savePreviewStartupPreference(
        device,
        profile: nextProfile,
        videoEncoder: _preferredScrcpyVideoEncoder(device),
        forceScreenrecord: false,
      ),
    );
  }

  Future<void> refreshSelectedDevicePreview({
    String? expectedDeviceId,
    int? sessionId,
  }) async {
    final device = state.selectedDevice;
    if (device == null ||
        !device.isAvailable ||
        _isPreviewSessionStale(sessionId, expectedDeviceId)) {
      state = state.copyWith(
        devicePreviewMode: DevicePreviewMode.idle,
        devicePreviewStreamUrl: null,
        devicePreviewNativeHost: null,
        devicePreviewNativePort: null,
        devicePreviewBackendName: null,
        devicePreviewRenderer: null,
        devicePreviewAspectRatio: null,
        devicePreviewVideoWidth: null,
        devicePreviewVideoHeight: null,
        selectedDevicePreviewBytes: null,
        isRefreshingDevicePreview: false,
        devicePreviewError: null,
        devicePreviewUpdatedAt: null,
        devicePreviewRetryAttempt: 0,
        manualRotationLockActive: false,
        isRotationRequestInFlight: false,
      );
      return;
    }
    if (_isCapturingPreview) return;

    final deviceId = device.id;
    _isCapturingPreview = true;
    state = state.copyWith(
      devicePreviewMode: DevicePreviewMode.fallbackScreenshot,
      devicePreviewStreamUrl: null,
      devicePreviewNativeHost: null,
      devicePreviewNativePort: null,
      devicePreviewBackendName: 'screenshot',
      devicePreviewRenderer: DevicePreviewRendererKind.screenshotFallback,
      isRefreshingDevicePreview: true,
      devicePreviewError: null,
    );

    try {
      final bytes = await DevicePreviewService(
        _paths,
      ).captureScreen(deviceId, transportId: device.transportId);
      if (_isPreviewSessionStale(sessionId, deviceId)) return;
      state = state.copyWith(
        devicePreviewMode: DevicePreviewMode.fallbackScreenshot,
        devicePreviewStreamUrl: null,
        devicePreviewNativeHost: null,
        devicePreviewNativePort: null,
        devicePreviewBackendName: 'screenshot',
        devicePreviewRenderer: DevicePreviewRendererKind.screenshotFallback,
        selectedDevicePreviewBytes: bytes,
        isRefreshingDevicePreview: false,
        devicePreviewError: null,
        devicePreviewUpdatedAt: DateTime.now(),
      );
    } catch (e) {
      if (_isPreviewSessionStale(sessionId, deviceId)) return;
      state = state.copyWith(
        devicePreviewMode: DevicePreviewMode.fallbackScreenshot,
        devicePreviewStreamUrl: null,
        devicePreviewNativeHost: null,
        devicePreviewNativePort: null,
        devicePreviewBackendName: 'screenshot',
        devicePreviewRenderer: DevicePreviewRendererKind.screenshotFallback,
        isRefreshingDevicePreview: false,
        devicePreviewError: 'Preview unavailable: $e',
      );
    } finally {
      _isCapturingPreview = false;
    }
  }

  void fallbackDevicePreview(String message) {
    final device = state.selectedDevice;
    if (device != null && DevicePreviewService.isScrcpyEncoderCrash(message)) {
      final sessionId = _previewSessionId;
      unawaited(
        _recoverFromScrcpyEncoderCrash(
          sessionId,
          device,
          renderer: state.devicePreviewRenderer ?? _defaultPreviewRenderer,
        ),
      );
      return;
    }

    if (device != null && _isSoftwareScrcpyPreviewActive) {
      final sessionId = _previewSessionId;
      unawaited(_switchPreviewToScreenrecordFallback(sessionId, device));
      return;
    }

    if (device != null &&
        (state.devicePreviewBackendName?.startsWith('screenrecord') ?? false)) {
      final sessionId = _previewSessionId;
      unawaited(_switchPreviewToScreenshotFallback(sessionId, device));
      return;
    }

    if (_isAdbDeviceNotFoundError(message)) {
      unawaited(
        _restartPreviewAfterDeviceRefresh(
          state.selectedDeviceId,
          unavailableMessage: 'Device disconnected or no longer available',
        ),
      );
      return;
    }
    unawaited(_setPreviewUnavailable('Low-latency preview failed: $message'));
  }

  Future<void> handlePreviewPointer({
    required DevicePreviewPointerPhase phase,
    required double normalizedX,
    required double normalizedY,
    required int videoWidth,
    required int videoHeight,
  }) {
    if (_isRotationRequestInFlight) {
      return Future<void>.value();
    }
    final previous = _previewPointerQueue;
    final next = () async {
      try {
        await previous;
      } catch (_) {}

      try {
        await _handlePreviewPointer(
          phase: phase,
          normalizedX: normalizedX,
          normalizedY: normalizedY,
          videoWidth: videoWidth,
          videoHeight: videoHeight,
        );
      } catch (_) {}
    }();
    _previewPointerQueue = next;
    return next;
  }

  Future<void> handlePreviewScroll({
    required double normalizedX,
    required double normalizedY,
    required double hScroll,
    required double vScroll,
    required int videoWidth,
    required int videoHeight,
  }) async {
    if (_isRotationRequestInFlight) {
      return;
    }
    final safeHScroll = hScroll.isFinite ? hScroll : 0.0;
    final safeVScroll = vScroll.isFinite ? vScroll : 0.0;
    if (safeHScroll == 0 && safeVScroll == 0) {
      return;
    }

    final session = _previewStreamSession;
    if (session != null &&
        _shouldUsePreviewControl(session) &&
        videoWidth > 0 &&
        videoHeight > 0) {
      await _handleWheelTouchScroll(
        session: session,
        normalizedX: normalizedX,
        normalizedY: normalizedY,
        hScroll: safeHScroll,
        vScroll: safeVScroll,
        videoWidth: videoWidth,
        videoHeight: videoHeight,
      );
      return;
    }

    final device = state.selectedDevice;
    if (device != null) {
      _scheduleAdbScrollFallback(
        normalizedX: normalizedX,
        normalizedY: normalizedY,
        hScroll: safeHScroll,
        vScroll: safeVScroll,
      );
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _devicePoller?.cancel();
    _deviceRefreshDebounce?.cancel();
    _deviceChangeSub?.cancel();
    _displayRotationPoller?.cancel();
    _stopRotationLeaseRenewal();
    _cancelPreviewRetry();
    _nativePreviewVideoConnectedSub?.cancel();
    _nativePreviewPointerSub?.cancel();
    _stopPreviewPolling();
    unawaited(_stopRotationReleaseGuard());
    super.dispose();
  }

  String? _resolveSelectedDeviceId(List<ConnectedDevice> devices) {
    final currentId = state.selectedDeviceId;
    if (currentId != null) {
      for (final device in devices) {
        if (device.id == currentId && device.isAvailable) return device.id;
      }
    }
    for (final device in devices) {
      if (device.isAvailable) return device.id;
    }
    return devices.isEmpty ? null : devices.first.id;
  }

  int? _transportIdFor(List<ConnectedDevice> devices, String? deviceId) {
    if (deviceId == null) return null;
    for (final device in devices) {
      if (device.id == deviceId) {
        return device.transportId;
      }
    }
    return null;
  }

  bool _isDeviceAvailable(
    List<ConnectedDevice> devices,
    String? deviceId,
    int? transportId,
  ) {
    if (deviceId == null) return false;
    for (final device in devices) {
      if (device.id != deviceId || !device.isAvailable) {
        continue;
      }
      if (device.transportId == null || transportId == null) {
        return true;
      }
      return device.transportId == transportId;
    }
    return false;
  }

  void _syncPreviewPolling() {
    final selectedDevice = state.selectedDevice;
    if (selectedDevice == null || !selectedDevice.isAvailable) {
      _stopPreviewPolling();
      return;
    }

    if (state.devicePreviewMode == DevicePreviewMode.unavailable) {
      return;
    }

    _startPreviewSession(selectedDevice);
  }

  void _stopPreviewPolling() {
    _cancelPreviewRetry();
    _previewSessionId++;
    _previewDeviceId = null;
    _previewDeviceTransportId = null;
    _rotationSessionReleaseToken = null;
    _setManualRotationLockActive(false);
    _setRotationRequestInFlight(false);
    unawaited(_releaseActiveRotationOverride());
    unawaited(_stopPreviewStream());
  }

  void _startPreviewSession(ConnectedDevice device) {
    if (_previewDeviceId == device.id &&
        _previewDeviceTransportId == device.transportId &&
        state.devicePreviewMode != DevicePreviewMode.idle &&
        state.devicePreviewMode != DevicePreviewMode.unavailable) {
      return;
    }
    _previewSessionId++;
    _previewDeviceId = device.id;
    _previewDeviceTransportId = device.transportId;
    _rotationSessionReleaseToken = DevicePreviewService(
      _paths,
    ).newRotationReleaseToken();
    final sessionId = _previewSessionId;
    unawaited(_startPrimedPreviewSession(sessionId, device));
  }

  Future<void> _startPrimedPreviewSession(
    int sessionId,
    ConnectedDevice device,
  ) async {
    try {
      await DevicePreviewService(_paths).repairPendingRotationOverride(
        device.id,
        transportId: device.transportId,
      );
    } catch (e, st) {
      _logDeviceRotationFailure(e, st);
    }
    if (_isPreviewSessionStale(sessionId, device.id)) return;
    await _primeDeviceForPreview(device, waitBriefly: true);
    if (_isPreviewSessionStale(sessionId, device.id)) return;
    await _syncPreviewRotationForSession(
      sessionId,
      device,
      syncToObservedDisplayRotation: state.shouldSyncPreviewRotationFromDevice,
    );
    if (_isPreviewSessionStale(sessionId, device.id)) return;
    unawaited(_captureStartupPreviewFrame(sessionId, device));
    await _restartStreamingPreviewForRotation(
      sessionId,
      device,
      state.rotationTurns,
    );
  }

  Future<void> _primeDeviceForPreview(
    ConnectedDevice device, {
    bool waitBriefly = false,
  }) {
    final now = DateTime.now();
    final lastWakeAt = _lastWakeAt;
    if (_lastWakeDeviceId == device.id &&
        lastWakeAt != null &&
        now.difference(lastWakeAt) < _deviceWakeMinInterval) {
      return Future<void>.value();
    }

    _lastWakeDeviceId = device.id;
    _lastWakeAt = now;
    final wake = DevicePreviewService(_paths)
        .wakeDevice(device.id, transportId: device.transportId)
        .catchError((Object e, StackTrace st) {
          _logDeviceWakeFailure(e, st);
        });
    if (!waitBriefly) {
      unawaited(wake);
      return Future<void>.value();
    }
    return wake.timeout(_deviceWakePrimeWait, onTimeout: () {});
  }

  Future<void> _startStreamingPreview(
    int sessionId,
    ConnectedDevice device, {
    required DevicePreviewRendererKind renderer,
    bool forceScreenrecord = false,
    String? videoEncoder,
    int? displayRotation,
  }) async {
    _cancelPreviewRetry();
    await _stopPreviewStream();
    if (_isPreviewSessionStale(sessionId, device.id)) return;

    final startupBridgeFrame = state.selectedDevicePreviewBytes;
    state = state.copyWith(
      devicePreviewMode: DevicePreviewMode.starting,
      devicePreviewStreamUrl: null,
      devicePreviewNativeHost: null,
      devicePreviewNativePort: null,
      devicePreviewBackendName: null,
      devicePreviewRenderer: null,
      devicePreviewAspectRatio: null,
      devicePreviewVideoWidth: null,
      devicePreviewVideoHeight: null,
      selectedDevicePreviewBytes: startupBridgeFrame,
      isRefreshingDevicePreview: startupBridgeFrame == null,
      devicePreviewError: null,
      devicePreviewUpdatedAt: startupBridgeFrame == null
          ? null
          : state.devicePreviewUpdatedAt,
    );

    try {
      final session = await DevicePreviewService(_paths).startStream(
        device.id,
        transportId: device.transportId,
        profile: _previewQualityProfile,
        preferredRenderer: renderer,
        videoEncoder: videoEncoder,
        forceScreenrecord: forceScreenrecord,
        displayRotation: displayRotation,
        allowScreenrecordFallback: false,
      );
      if (_isPreviewSessionStale(sessionId, device.id)) {
        await session.stop();
        return;
      }

      _previewStreamSession = session;
      _cachePreviewAdbInputScreenSize(device, session.adbInputScreenSize);
      unawaited(_primeDeviceForPreview(device));
      _rememberSuccessfulPreviewStartup(
        device,
        session,
        forceScreenrecord: forceScreenrecord,
        videoEncoder: videoEncoder,
      );
      _warmPreviewControlSocket(session);
      _previewStreamErrorSub = session.errors.listen((message) {
        if (_isPreviewSessionStale(sessionId, device.id)) return;
        fallbackDevicePreview(message);
      });

      state = state.copyWith(
        devicePreviewMode: DevicePreviewMode.streaming,
        devicePreviewStreamUrl: session.uri?.toString(),
        devicePreviewNativeHost: session.nativeStreamHost,
        devicePreviewNativePort: session.nativeStreamPort,
        devicePreviewBackendName: session.backendName,
        devicePreviewRenderer: session.preferredRenderer,
        devicePreviewAspectRatio: session.aspectRatio,
        devicePreviewVideoWidth: session.videoWidth,
        devicePreviewVideoHeight: session.videoHeight,
        selectedDevicePreviewBytes: state.selectedDevicePreviewBytes,
        isRefreshingDevicePreview: false,
        devicePreviewError: null,
        devicePreviewUpdatedAt: DateTime.now(),
        devicePreviewRetryAttempt: 0,
      );
    } catch (e) {
      if (_isPreviewSessionStale(sessionId, device.id)) return;
      if (_isAdbDeviceNotFoundError(e)) {
        await _restartPreviewAfterDeviceRefresh(
          device.id,
          unavailableMessage: 'Device disconnected or no longer available',
        );
        return;
      }
      if (!forceScreenrecord && DevicePreviewService.isScrcpyEncoderCrash(e)) {
        await _recoverFromScrcpyEncoderCrash(
          sessionId,
          device,
          renderer: renderer,
        );
        return;
      }
      if (!forceScreenrecord && videoEncoder != null) {
        await _switchPreviewToScreenrecordFallback(sessionId, device);
        return;
      }
      if (forceScreenrecord) {
        await _switchPreviewToScreenshotFallback(sessionId, device);
        return;
      }
      await _setPreviewUnavailable('Low-latency preview unavailable: $e');
    }
  }

  Future<void> _captureStartupPreviewFrame(
    int sessionId,
    ConnectedDevice startupDevice,
  ) async {
    if (_isCapturingPreview ||
        _isPreviewSessionStale(sessionId, startupDevice.id)) {
      return;
    }

    final device = state.selectedDevice;
    if (device == null ||
        device.id != startupDevice.id ||
        device.transportId != startupDevice.transportId) {
      return;
    }

    _isCapturingPreview = true;
    try {
      final bytes = await DevicePreviewService(
        _paths,
      ).captureScreen(device.id, transportId: device.transportId);
      if (_isPreviewSessionStale(sessionId, device.id)) return;
      if (state.selectedDevice?.transportId != device.transportId) return;
      if (!_canApplyStartupBridgeFrame) return;

      state = state.copyWith(
        selectedDevicePreviewBytes: bytes,
        isRefreshingDevicePreview: false,
        devicePreviewError: null,
        devicePreviewUpdatedAt: DateTime.now(),
      );
    } catch (e, st) {
      if (!_isPreviewSessionStale(sessionId, startupDevice.id)) {
        _logStartupPreviewFrameFailure(e, st);
      }
    } finally {
      _isCapturingPreview = false;
    }
  }

  bool get _canApplyStartupBridgeFrame {
    return switch (state.devicePreviewMode) {
      DevicePreviewMode.idle ||
      DevicePreviewMode.starting ||
      DevicePreviewMode.streaming => true,
      DevicePreviewMode.fallbackScreenshot ||
      DevicePreviewMode.unavailable => false,
    };
  }

  Future<void> _switchPreviewToScreenrecordFallback(
    int sessionId,
    ConnectedDevice device,
  ) async {
    if (_isPreviewSessionStale(sessionId, device.id)) return;
    _screenrecordPreferredDeviceIds.add(device.id);
    await _startStreamingPreview(
      sessionId,
      device,
      renderer: _defaultPreviewRenderer,
      forceScreenrecord: true,
      displayRotation: _currentDisplayRotation,
    );
  }

  Future<void> _switchPreviewToScreenshotFallback(
    int sessionId,
    ConnectedDevice device,
  ) async {
    if (_isPreviewSessionStale(sessionId, device.id)) return;
    await _startScreenshotPreviewFallback(sessionId, device);
  }

  Future<void> _startScreenshotPreviewFallback(
    int sessionId,
    ConnectedDevice device,
  ) async {
    await _stopPreviewStream();
    if (_isPreviewSessionStale(sessionId, device.id)) return;

    _previewDeviceId = device.id;
    _previewDeviceTransportId = device.transportId;
    state = state.copyWith(
      devicePreviewMode: DevicePreviewMode.fallbackScreenshot,
      devicePreviewStreamUrl: null,
      devicePreviewNativeHost: null,
      devicePreviewNativePort: null,
      devicePreviewBackendName: 'screenshot-live',
      devicePreviewRenderer: DevicePreviewRendererKind.screenshotFallback,
      isRefreshingDevicePreview: state.selectedDevicePreviewBytes == null,
      devicePreviewError: null,
    );

    await _captureScreenshotPreviewFrame(sessionId, device);
    if (_isPreviewSessionStale(sessionId, device.id)) return;

    _screenshotPreviewTimer?.cancel();
    _screenshotPreviewTimer = Timer.periodic(
      const Duration(milliseconds: 900),
      (_) => unawaited(_captureScreenshotPreviewFrame(sessionId, device)),
    );
  }

  Future<void> _captureScreenshotPreviewFrame(
    int sessionId,
    ConnectedDevice fallbackDevice,
  ) async {
    if (_isCapturingPreview ||
        _isPreviewSessionStale(sessionId, fallbackDevice.id)) {
      return;
    }

    final device = state.selectedDevice;
    if (device == null || device.id != fallbackDevice.id) {
      return;
    }

    _isCapturingPreview = true;
    try {
      final bytes = await DevicePreviewService(
        _paths,
      ).captureScreen(device.id, transportId: device.transportId);
      if (_isPreviewSessionStale(sessionId, device.id)) return;
      state = state.copyWith(
        devicePreviewMode: DevicePreviewMode.fallbackScreenshot,
        devicePreviewStreamUrl: null,
        devicePreviewNativeHost: null,
        devicePreviewNativePort: null,
        devicePreviewBackendName: 'screenshot-live',
        devicePreviewRenderer: DevicePreviewRendererKind.screenshotFallback,
        selectedDevicePreviewBytes: bytes,
        isRefreshingDevicePreview: false,
        devicePreviewError: null,
        devicePreviewUpdatedAt: DateTime.now(),
      );
    } catch (e) {
      if (_isPreviewSessionStale(sessionId, fallbackDevice.id)) return;
      if (_isAdbDeviceNotFoundError(e)) {
        _screenshotPreviewTimer?.cancel();
        _screenshotPreviewTimer = null;
        await _restartPreviewAfterDeviceRefresh(
          fallbackDevice.id,
          unavailableMessage: 'Device disconnected or no longer available',
        );
        return;
      }

      state = state.copyWith(
        devicePreviewMode: DevicePreviewMode.fallbackScreenshot,
        devicePreviewStreamUrl: null,
        devicePreviewNativeHost: null,
        devicePreviewNativePort: null,
        devicePreviewBackendName: 'screenshot-live',
        devicePreviewRenderer: DevicePreviewRendererKind.screenshotFallback,
        isRefreshingDevicePreview: false,
        devicePreviewError: state.selectedDevicePreviewBytes == null
            ? 'Preview unavailable: $e'
            : null,
      );
    } finally {
      _isCapturingPreview = false;
    }
  }

  Future<void> _setPreviewUnavailable(String message) async {
    await _stopPreviewStream();
    unawaited(_releaseActiveRotationOverride());
    final nextRetryAttempt = state.devicePreviewRetryAttempt + 1;
    final expectedDeviceId = state.selectedDeviceId;
    state = state.copyWith(
      devicePreviewMode: DevicePreviewMode.unavailable,
      devicePreviewStreamUrl: null,
      devicePreviewNativeHost: null,
      devicePreviewNativePort: null,
      devicePreviewBackendName: null,
      devicePreviewRenderer: null,
      devicePreviewAspectRatio: null,
      devicePreviewVideoWidth: null,
      devicePreviewVideoHeight: null,
      selectedDevicePreviewBytes: null,
      isRefreshingDevicePreview: false,
      devicePreviewError: message,
      devicePreviewRetryAttempt: nextRetryAttempt,
      manualRotationLockActive: false,
      isRotationRequestInFlight: false,
    );
    _schedulePreviewRetry(expectedDeviceId, nextRetryAttempt);
  }

  void _schedulePreviewRetry(String? expectedDeviceId, int attempt) {
    if (expectedDeviceId == null) return;
    _previewRetryTimer?.cancel();
    final delaySeconds = min(20, max(2, attempt * 2));
    _previewRetryTimer = Timer(Duration(seconds: delaySeconds), () {
      _previewRetryTimer = null;
      if (state.selectedDeviceId != expectedDeviceId) return;
      _retryPreview();
    });
  }

  void _cancelPreviewRetry() {
    _previewRetryTimer?.cancel();
    _previewRetryTimer = null;
  }

  Future<void> _stopPreviewStream() async {
    _screenshotPreviewTimer?.cancel();
    _screenshotPreviewTimer = null;
    await _finishActiveWheelTouchScroll();
    _adbScrollTimer?.cancel();
    _adbScrollTimer = null;
    _clearPendingAdbScroll();
    _clearAdbPointerState();
    final errorSub = _previewStreamErrorSub;
    final session = _previewStreamSession;
    _previewStreamErrorSub = null;
    _previewStreamSession = null;
    await errorSub?.cancel();
    await session?.stop();
  }

  Future<void> _restartStreamingPreviewForRotation(
    int sessionId,
    ConnectedDevice device,
    double turns,
  ) {
    return _startStreamingPreview(
      sessionId,
      device,
      renderer: state.devicePreviewRenderer ?? _defaultPreviewRenderer,
      forceScreenrecord: _shouldForceScreenrecord(device),
      videoEncoder: _preferredScrcpyVideoEncoder(device),
      displayRotation: DevicePreviewDisplayRotation.fromTurns(turns),
    );
  }

  Future<void> _syncPreviewRotationForSession(
    int sessionId,
    ConnectedDevice device, {
    bool syncToObservedDisplayRotation = false,
  }) async {
    if (syncToObservedDisplayRotation &&
        state.shouldSyncPreviewRotationFromDevice) {
      try {
        final observedRotation = await DevicePreviewService(
          _paths,
        ).readDisplayRotation(device.id, transportId: device.transportId);
        if (_isPreviewSessionStale(sessionId, device.id)) {
          return;
        }
        if (DevicePreviewDisplayRotation.fromTurns(state.rotationTurns) !=
            observedRotation) {
          _applyPreviewDisplayRotation(observedRotation, device: device);
        }
      } catch (e, st) {
        _logDeviceRotationFailure(e, st);
      }
    }

    if (_isPreviewSessionStale(sessionId, device.id)) {
      return;
    }
  }

  Future<void> _syncDeviceRotationAndRefreshPreview(
    int sessionId,
    ConnectedDevice device,
    int targetRotation,
    int syncGeneration, {
    required bool restartPreviewAfterRotation,
  }) async {
    int? rotationRequestGeneration;
    var releaseRotationRequest = false;
    _setRotationRequestInFlight(true);

    try {
      rotationRequestGeneration = await _requestDeviceRotationForPreview(
        device,
        targetRotation,
      );
      if (_isRotationSyncStale(syncGeneration, sessionId, device)) {
        releaseRotationRequest = true;
        return;
      }
      if (rotationRequestGeneration == null) {
        _setManualRotationLockActive(false);
        if (restartPreviewAfterRotation) {
          await _restartAxisChangingPreview(sessionId, device);
        }
        return;
      }

      final observedRotation = await _waitForDisplayRotation(
        sessionId,
        device,
        targetRotation,
      );
      if (_isRotationSyncStale(syncGeneration, sessionId, device)) {
        releaseRotationRequest = true;
        return;
      }

      final previewRotation = previewRotationAfterForcedDeviceRequest(
        targetRotation: targetRotation,
        observedRotation: observedRotation,
      );
      if (DevicePreviewDisplayRotation.fromTurns(state.rotationTurns) !=
          previewRotation) {
        _applyPreviewDisplayRotation(previewRotation, device: device);
      }
      if (restartPreviewAfterRotation) {
        await _restartAxisChangingPreview(sessionId, device);
      }
    } catch (e, st) {
      _logDeviceRotationFailure(e, st);
    } finally {
      if (releaseRotationRequest && rotationRequestGeneration != null) {
        await _releaseRotationOverrideForDevice(
          device.id,
          transportId: device.transportId,
          generation: rotationRequestGeneration,
        );
      }
      if (syncGeneration == _rotationSyncGeneration) {
        _setRotationRequestInFlight(false);
      }
    }
  }

  Future<int?> _requestDeviceRotationForPreview(
    ConnectedDevice device,
    int rotation,
  ) {
    final generation = _rotationOverrideGeneration + 1;
    _rotationOverrideGeneration = generation;
    _rotationOverrideDeviceId = device.id;
    _rotationOverrideTransportId = device.transportId;
    _rotationOverrideTargetRotation = DevicePreviewDisplayRotation.fromTurns(
      DevicePreviewDisplayRotation.turnsFromRotation(rotation),
    );
    return _queueDeviceRotationTask(() async {
      final service = DevicePreviewService(_paths);
      final releaseToken =
          _rotationSessionReleaseToken ?? service.newRotationReleaseToken();
      _rotationSessionReleaseToken = releaseToken;
      DeviceRotationReleaseGuard? releaseGuard;
      try {
        releaseGuard = await service.startRotationReleaseGuard(
          device.id,
          transportId: device.transportId,
          token: releaseToken,
        );
        await service.requestUserRotationForPreview(
          device.id,
          transportId: device.transportId,
          rotation: rotation,
          releaseToken: releaseToken,
        );
        if (_isActiveRotationOverride(
          device.id,
          device.transportId,
          generation: generation,
        )) {
          _replaceRotationReleaseGuard(releaseGuard, releaseToken);
          _startRotationLeaseRenewal(device, generation);
        } else {
          await releaseGuard.stop();
        }
        return generation;
      } catch (e, st) {
        await releaseGuard?.stop();
        if (_isActiveRotationOverride(
          device.id,
          device.transportId,
          generation: generation,
        )) {
          _rotationOverrideDeviceId = null;
          _rotationOverrideTransportId = null;
          _rotationOverrideTargetRotation = null;
          _setManualRotationLockActive(false);
          _setRotationRequestInFlight(false);
          _stopRotationLeaseRenewal();
          await _stopRotationReleaseGuard();
        }
        _logDeviceRotationFailure(e, st);
        return null;
      }
    });
  }

  Future<int?> _waitForDisplayRotation(
    int sessionId,
    ConnectedDevice device,
    int targetRotation,
  ) async {
    final deadline = DateTime.now().add(const Duration(milliseconds: 900));
    int? lastObservedRotation;

    while (DateTime.now().isBefore(deadline) &&
        !_isPreviewSessionStale(sessionId, device.id)) {
      try {
        final rotation = await DevicePreviewService(
          _paths,
        ).readDisplayRotation(device.id, transportId: device.transportId);
        lastObservedRotation = rotation;
        if (rotation == targetRotation) {
          return rotation;
        }
      } catch (e, st) {
        _logDeviceRotationFailure(e, st);
        return lastObservedRotation;
      }

      await Future<void>.delayed(const Duration(milliseconds: 120));
    }

    return lastObservedRotation;
  }

  Future<void> _pollDisplayRotation() async {
    if (_isPollingDisplayRotation) {
      return;
    }

    final device = state.selectedDevice;
    if (device == null ||
        !device.isAvailable ||
        !_shouldPollDisplayRotation ||
        (_isRotationRequestInFlight &&
            _rotationOverrideDeviceId == device.id) ||
        state.manualRotationLockActive ||
        _hasActiveForcedPreviewRotation(device)) {
      return;
    }

    _isPollingDisplayRotation = true;
    try {
      final rotation = await DevicePreviewService(
        _paths,
      ).readDisplayRotation(device.id, transportId: device.transportId);
      await _syncPreviewToObservedDisplayRotation(device, rotation);
    } catch (e, st) {
      if (_isAdbDeviceNotFoundError(e)) {
        return;
      }
      _logDeviceRotationFailure(e, st);
    } finally {
      _isPollingDisplayRotation = false;
    }
  }

  Future<void> _syncPreviewToObservedDisplayRotation(
    ConnectedDevice device,
    int rotation,
  ) async {
    final selectedDevice = state.selectedDevice;
    if (selectedDevice == null ||
        !selectedDevice.isAvailable ||
        selectedDevice.id != device.id ||
        selectedDevice.transportId != device.transportId ||
        !_shouldPollDisplayRotation ||
        state.manualRotationLockActive) {
      return;
    }

    if (_hasActiveForcedPreviewRotation(selectedDevice)) {
      return;
    }

    if (DevicePreviewDisplayRotation.fromTurns(state.rotationTurns) ==
        rotation) {
      return;
    }

    final shouldRestartPreview = _shouldRestartPreviewAfterAxisChange(
      swapsAxes: state.swapsPreviewAxesForDisplayRotation(rotation),
      device: selectedDevice,
    );
    _applyPreviewDisplayRotation(rotation, device: device);
    final sessionId = shouldRestartPreview
        ? _beginAxisChangingPreviewRestart(selectedDevice)
        : _previewSessionId;
    if (shouldRestartPreview) {
      await _restartAxisChangingPreview(sessionId, selectedDevice);
    }
  }

  void _applyPreviewDisplayRotation(int rotation, {ConnectedDevice? device}) {
    final swapsAxes = state.swapsPreviewAxesForDisplayRotation(rotation);
    state = state.copyWithDisplayRotation(rotation);

    if (swapsAxes && device != null) {
      _swapCachedPreviewAdbInputScreenSize(device);
    }
  }

  void _setManualRotationLockActive(bool active) {
    if (_isDisposed || state.manualRotationLockActive == active) {
      return;
    }
    state = state.copyWith(manualRotationLockActive: active);
  }

  void _setRotationRequestInFlight(bool active) {
    _isRotationRequestInFlight = active;
    if (active) {
      _clearAdbPointerState();
      _cancelWheelTouchScroll();
      _adbScrollTimer?.cancel();
      _adbScrollTimer = null;
      _clearPendingAdbScroll();
    }
    if (_isDisposed || state.isRotationRequestInFlight == active) {
      return;
    }
    state = state.copyWith(isRotationRequestInFlight: active);
  }

  bool _shouldRestartPreviewAfterAxisChange({
    required bool swapsAxes,
    required ConnectedDevice? device,
  }) {
    if (!swapsAxes || device == null || !device.isAvailable) {
      return false;
    }
    return switch (state.devicePreviewMode) {
      DevicePreviewMode.starting ||
      DevicePreviewMode.streaming ||
      DevicePreviewMode.fallbackScreenshot => true,
      DevicePreviewMode.idle || DevicePreviewMode.unavailable => false,
    };
  }

  int _beginAxisChangingPreviewRestart(ConnectedDevice device) {
    _previewSessionId++;
    _previewDeviceId = device.id;
    _previewDeviceTransportId = device.transportId;
    _cancelPreviewRetry();
    unawaited(_stopPreviewStream());
    state = state.copyWith(
      devicePreviewMode: DevicePreviewMode.starting,
      devicePreviewStreamUrl: null,
      devicePreviewNativeHost: null,
      devicePreviewNativePort: null,
      devicePreviewBackendName: null,
      selectedDevicePreviewBytes: null,
      isRefreshingDevicePreview: true,
      devicePreviewError: null,
      devicePreviewUpdatedAt: null,
      devicePreviewRetryAttempt: 0,
    );
    return _previewSessionId;
  }

  Future<void> _restartAxisChangingPreview(
    int sessionId,
    ConnectedDevice device,
  ) async {
    if (_isPreviewSessionStale(sessionId, device.id)) {
      return;
    }
    if (state.devicePreviewRenderer ==
        DevicePreviewRendererKind.screenshotFallback) {
      await _startScreenshotPreviewFallback(sessionId, device);
      return;
    }
    await _restartStreamingPreviewForRotation(
      sessionId,
      device,
      state.rotationTurns,
    );
  }

  bool _isRotationSyncStale(
    int syncGeneration,
    int sessionId,
    ConnectedDevice device,
  ) {
    if (syncGeneration != _rotationSyncGeneration) {
      return true;
    }
    if (_isPreviewSessionStale(sessionId, device.id)) {
      return true;
    }
    final selectedDevice = state.selectedDevice;
    return selectedDevice == null ||
        selectedDevice.transportId != device.transportId;
  }

  bool get _shouldPollDisplayRotation {
    return switch (state.devicePreviewMode) {
      DevicePreviewMode.streaming ||
      DevicePreviewMode.fallbackScreenshot => true,
      DevicePreviewMode.idle ||
      DevicePreviewMode.starting ||
      DevicePreviewMode.unavailable => false,
    };
  }

  Future<void> _releaseActiveRotationOverride() {
    final deviceId = _rotationOverrideDeviceId;
    if (deviceId == null) {
      return Future<void>.value();
    }

    return _releaseRotationOverrideForDevice(
      deviceId,
      transportId: _rotationOverrideTransportId,
    );
  }

  Future<void> _repairPendingRotationOverrides(
    List<ConnectedDevice> devices,
  ) async {
    for (final device in devices) {
      if (!device.isAvailable) continue;
      if (_isRotationRequestInFlight &&
          device.id == _rotationOverrideDeviceId) {
        continue;
      }
      if (state.shouldPreservePreviewRotationOverride(
            device.id,
            transportId: device.transportId,
          ) &&
          _isActiveRotationOverride(device.id, device.transportId)) {
        continue;
      }
      try {
        await DevicePreviewService(_paths).repairPendingRotationOverride(
          device.id,
          transportId: device.transportId,
        );
      } catch (e, st) {
        _logDeviceRotationFailure(e, st);
      }
    }
  }

  Future<void> _releaseRotationOverrideForDevice(
    String? deviceId, {
    int? transportId,
    int? generation,
  }) {
    if (deviceId == null) {
      return Future<void>.value();
    }

    return _queueDeviceRotationTask(() async {
      if (generation != null &&
          !_isActiveRotationOverride(
            deviceId,
            transportId,
            generation: generation,
          )) {
        return;
      }

      try {
        await DevicePreviewService(
          _paths,
        ).releaseRotationRequest(deviceId, transportId: transportId);
      } catch (e, st) {
        _logDeviceRotationFailure(e, st);
      } finally {
        if (_isActiveRotationOverride(
          deviceId,
          transportId,
          generation: generation,
        )) {
          _rotationOverrideDeviceId = null;
          _rotationOverrideTransportId = null;
          _rotationOverrideTargetRotation = null;
          _setManualRotationLockActive(false);
          _setRotationRequestInFlight(false);
          _stopRotationLeaseRenewal();
          await _stopRotationReleaseGuard();
        }
      }
    });
  }

  bool _isActiveRotationOverride(
    String deviceId,
    int? transportId, {
    int? generation,
  }) {
    if (generation != null && _rotationOverrideGeneration != generation) {
      return false;
    }
    if (_rotationOverrideDeviceId != deviceId) {
      return false;
    }
    final activeTransportId = _rotationOverrideTransportId;
    if (activeTransportId == null || transportId == null) {
      return true;
    }
    return activeTransportId == transportId;
  }

  bool _hasActiveForcedPreviewRotation(ConnectedDevice device) {
    return _rotationOverrideTargetRotation != null &&
        _isActiveRotationOverride(device.id, device.transportId);
  }

  void _startRotationLeaseRenewal(ConnectedDevice device, int generation) {
    _stopRotationLeaseRenewal();
    _rotationLeaseRenewalTimer = Timer.periodic(
      _rotationLeaseRenewInterval,
      (_) => _renewRotationReleaseLease(
        device.id,
        transportId: device.transportId,
        generation: generation,
      ),
    );
  }

  void _stopRotationLeaseRenewal() {
    _rotationLeaseRenewalTimer?.cancel();
    _rotationLeaseRenewalTimer = null;
  }

  void _replaceRotationReleaseGuard(
    DeviceRotationReleaseGuard guard,
    String token,
  ) {
    final previous = _rotationReleaseGuard;
    _rotationReleaseGuard = guard;
    _rotationReleaseToken = token;
    if (previous != null && previous != guard) {
      unawaited(previous.stop());
    }
  }

  Future<void> _stopRotationReleaseGuard() async {
    final guard = _rotationReleaseGuard;
    _rotationReleaseGuard = null;
    _rotationReleaseToken = null;
    await guard?.stop();
  }

  void _renewRotationReleaseLease(
    String deviceId, {
    int? transportId,
    required int generation,
  }) {
    final token = _rotationReleaseToken;
    if (token == null) {
      _stopRotationLeaseRenewal();
      return;
    }

    if (!_shouldRenewRotationReleaseLease(
      deviceId,
      transportId: transportId,
      generation: generation,
    )) {
      _stopRotationLeaseRenewal();
      return;
    }

    unawaited(
      _queueDeviceRotationTask(() async {
        if (!_shouldRenewRotationReleaseLease(
              deviceId,
              transportId: transportId,
              generation: generation,
            ) ||
            _rotationReleaseToken != token) {
          return;
        }

        try {
          await DevicePreviewService(_paths).renewRotationReleaseLease(
            deviceId,
            transportId: transportId,
            token: token,
          );
        } catch (e, st) {
          _logDeviceRotationFailure(e, st);
        }
      }),
    );
  }

  bool _shouldRenewRotationReleaseLease(
    String deviceId, {
    int? transportId,
    required int generation,
  }) {
    return !_isDisposed &&
        state.isMirrorPreviewActive &&
        _isActiveRotationOverride(
          deviceId,
          transportId,
          generation: generation,
        );
  }

  Future<T> _queueDeviceRotationTask<T>(Future<T> Function() task) {
    final next = _deviceRotationQueue.then(
      (_) => task(),
      onError: (_) => task(),
    );
    _deviceRotationQueue = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  void _logDeviceRotationFailure(Object error, StackTrace stackTrace) {
    developer.log(
      'Unable to sync/restore Android device rotation.',
      name: 'PhoneMirrorController',
      error: error,
      stackTrace: stackTrace,
    );
  }

  void _logDeviceWakeFailure(Object error, StackTrace stackTrace) {
    developer.log(
      'Unable to wake Android device for preview startup.',
      name: 'PhoneMirrorController',
      error: error,
      stackTrace: stackTrace,
    );
  }

  void _logStartupPreviewFrameFailure(Object error, StackTrace stackTrace) {
    developer.log(
      'Unable to capture startup preview frame.',
      name: 'PhoneMirrorController',
      error: error,
      stackTrace: stackTrace,
    );
  }

  Future<void> _handlePreviewPointer({
    required DevicePreviewPointerPhase phase,
    required double normalizedX,
    required double normalizedY,
    required int videoWidth,
    required int videoHeight,
  }) async {
    if (_isRotationRequestInFlight) {
      _clearAdbPointerState();
      return;
    }
    final session = _previewStreamSession;
    final device = state.selectedDevice;

    if (phase == DevicePreviewPointerPhase.down) {
      unawaited(_finishActiveWheelTouchScroll());
      _clearAdbPointerState();
      _adbPointerDownAt = DateTime.now();
      _adbPointerDownX = normalizedX;
      _adbPointerDownY = normalizedY;
      _adbPointerLastX = normalizedX;
      _adbPointerLastY = normalizedY;
    }

    final shouldTryControlSocket =
        session != null &&
        _shouldUsePreviewControl(session) &&
        videoWidth > 0 &&
        videoHeight > 0 &&
        (phase == DevicePreviewPointerPhase.down ||
            _previewPointerTransport == _PreviewPointerTransport.controlSocket);
    var attemptedControlSocket = false;
    var injectedWithControlSocket = false;
    if (shouldTryControlSocket) {
      attemptedControlSocket = true;
      if (phase == DevicePreviewPointerPhase.down) {
        _previewPointerTransport = _PreviewPointerTransport.controlSocket;
      }
      try {
        injectedWithControlSocket = await session.injectPointer(
          phase: phase,
          normalizedX: normalizedX,
          normalizedY: normalizedY,
          videoWidth: videoWidth,
          videoHeight: videoHeight,
        );
      } catch (e) {
        injectedWithControlSocket = false;
        await session.disableControl();
      }
    }

    if (injectedWithControlSocket) {
      if (phase == DevicePreviewPointerPhase.down) {
        _syncClipboardTextAfterControlTouch(session!);
      }
      if (phase == DevicePreviewPointerPhase.up ||
          phase == DevicePreviewPointerPhase.cancel) {
        _clearAdbPointerState();
      }
      return;
    }

    if (attemptedControlSocket &&
        phase != DevicePreviewPointerPhase.down &&
        _previewPointerTransport == _PreviewPointerTransport.controlSocket) {
      _previewPointerTransport = _PreviewPointerTransport.adbInput;
    }

    if (phase == DevicePreviewPointerPhase.down) {
      _previewPointerTransport = _PreviewPointerTransport.adbInput;
    }

    if (device != null) {
      await _handleAdbPointerFallback(
        device: device,
        phase: phase,
        normalizedX: normalizedX,
        normalizedY: normalizedY,
      );
    } else if (phase == DevicePreviewPointerPhase.up ||
        phase == DevicePreviewPointerPhase.cancel) {
      _clearAdbPointerState();
    }
  }

  Future<void> _handleAdbPointerFallback({
    required ConnectedDevice device,
    required DevicePreviewPointerPhase phase,
    required double normalizedX,
    required double normalizedY,
  }) async {
    switch (phase) {
      case DevicePreviewPointerPhase.down:
        _adbPointerDownAt = DateTime.now();
        _adbPointerDownX = normalizedX;
        _adbPointerDownY = normalizedY;
        _adbPointerLastX = normalizedX;
        _adbPointerLastY = normalizedY;
        return;
      case DevicePreviewPointerPhase.move:
        _adbPointerLastX = normalizedX;
        _adbPointerLastY = normalizedY;
        return;
      case DevicePreviewPointerPhase.cancel:
        _clearAdbPointerState();
        return;
      case DevicePreviewPointerPhase.up:
        final downAt = _adbPointerDownAt;
        final x = _adbPointerDownX ?? normalizedX;
        final y = _adbPointerDownY ?? normalizedY;
        final endX = _adbPointerLastX ?? normalizedX;
        final endY = _adbPointerLastY ?? normalizedY;
        final duration = downAt == null
            ? Duration.zero
            : DateTime.now().difference(downAt);
        _clearAdbPointerState();
        try {
          final service = DevicePreviewService(_paths);
          final screenSize = _cachedPreviewAdbInputScreenSize(device);
          final movedDistance = _normalizedDistance(x, y, endX, endY);
          if (movedDistance >= _adbDragSwipeThreshold) {
            await service.inputSwipe(
              device.id,
              transportId: device.transportId,
              screenSize: screenSize,
              startNormalizedX: x,
              startNormalizedY: y,
              endNormalizedX: endX,
              endNormalizedY: endY,
              duration: duration < const Duration(milliseconds: 80)
                  ? const Duration(milliseconds: 80)
                  : duration,
            );
          } else if (duration >= _adbLongPressThreshold) {
            await service.inputLongPress(
              device.id,
              transportId: device.transportId,
              screenSize: screenSize,
              normalizedX: x,
              normalizedY: y,
              duration: duration,
            );
          } else {
            await service.inputTap(
              device.id,
              transportId: device.transportId,
              screenSize: screenSize,
              normalizedX: normalizedX,
              normalizedY: normalizedY,
            );
          }
        } catch (e) {
          if (_isAdbDeviceNotFoundError(e)) {
            await _restartPreviewAfterDeviceRefresh(
              device.id,
              unavailableMessage: 'Device disconnected or no longer available',
            );
            return;
          }
        }
    }
  }

  Future<void> _handleWheelTouchScroll({
    required DevicePreviewStreamSession session,
    required double normalizedX,
    required double normalizedY,
    required double hScroll,
    required double vScroll,
    required int videoWidth,
    required int videoHeight,
  }) async {
    if (_previewPointerTransport == _PreviewPointerTransport.controlSocket) {
      return;
    }

    final now = DateTime.now();
    if (_wheelTouchX == null || _wheelTouchY == null) {
      _wheelTouchAnchorX = normalizedX;
      _wheelTouchAnchorY = normalizedY;
      _wheelTouchX = normalizedX;
      _wheelTouchY = normalizedY;
      _wheelTouchSession = session;
      _wheelTouchVideoWidth = videoWidth;
      _wheelTouchVideoHeight = videoHeight;
      _lastWheelTouchMoveAt = now;
      try {
        await session.injectPointer(
          phase: DevicePreviewPointerPhase.down,
          normalizedX: normalizedX,
          normalizedY: normalizedY,
          videoWidth: videoWidth,
          videoHeight: videoHeight,
        );
      } catch (_) {
        _cancelWheelTouchScroll();
        _scheduleAdbScrollFallback(
          normalizedX: normalizedX,
          normalizedY: normalizedY,
          hScroll: hScroll,
          vScroll: vScroll,
        );
        return;
      }
    } else {
      final lastMoveAt = _lastWheelTouchMoveAt;
      if (lastMoveAt != null &&
          now.difference(lastMoveAt) < _wheelTouchMinMoveInterval) {
        _scheduleWheelTouchEnd(
          session: session,
          videoWidth: videoWidth,
          videoHeight: videoHeight,
        );
        return;
      }
      _lastWheelTouchMoveAt = now;
    }

    final anchorX = _wheelTouchAnchorX ?? normalizedX;
    final anchorY = _wheelTouchAnchorY ?? normalizedY;
    final nextX = ((_wheelTouchX ?? normalizedX) + hScroll * _wheelTouchStep)
        .clamp(anchorX - _wheelTouchMaxOffset, anchorX + _wheelTouchMaxOffset)
        .clamp(0.02, 0.98)
        .toDouble();
    final nextY = ((_wheelTouchY ?? normalizedY) + vScroll * _wheelTouchStep)
        .clamp(anchorY - _wheelTouchMaxOffset, anchorY + _wheelTouchMaxOffset)
        .clamp(0.02, 0.98)
        .toDouble();
    _wheelTouchX = nextX;
    _wheelTouchY = nextY;

    try {
      await session.injectPointer(
        phase: DevicePreviewPointerPhase.move,
        normalizedX: nextX,
        normalizedY: nextY,
        videoWidth: videoWidth,
        videoHeight: videoHeight,
      );
      _scheduleWheelTouchEnd(
        session: session,
        videoWidth: videoWidth,
        videoHeight: videoHeight,
      );
    } catch (_) {
      _cancelWheelTouchScroll();
      _scheduleAdbScrollFallback(
        normalizedX: normalizedX,
        normalizedY: normalizedY,
        hScroll: hScroll,
        vScroll: vScroll,
      );
    }
  }

  void _scheduleWheelTouchEnd({
    required DevicePreviewStreamSession session,
    required int videoWidth,
    required int videoHeight,
  }) {
    _wheelTouchSession = session;
    _wheelTouchVideoWidth = videoWidth;
    _wheelTouchVideoHeight = videoHeight;
    _wheelTouchEndTimer?.cancel();
    _wheelTouchEndTimer = Timer(_wheelTouchEndDelay, () {
      unawaited(
        _finishWheelTouchScroll(
          session: session,
          videoWidth: videoWidth,
          videoHeight: videoHeight,
        ),
      );
    });
  }

  Future<void> _finishWheelTouchScroll({
    required DevicePreviewStreamSession session,
    required int videoWidth,
    required int videoHeight,
  }) async {
    final x = _wheelTouchX;
    final y = _wheelTouchY;
    _cancelWheelTouchScroll();
    if (x == null || y == null) return;
    try {
      await session.injectPointer(
        phase: DevicePreviewPointerPhase.up,
        normalizedX: x,
        normalizedY: y,
        videoWidth: videoWidth,
        videoHeight: videoHeight,
      );
    } catch (_) {}
  }

  Future<void> _finishActiveWheelTouchScroll() async {
    final session = _wheelTouchSession;
    final videoWidth = _wheelTouchVideoWidth;
    final videoHeight = _wheelTouchVideoHeight;
    if (session == null ||
        videoWidth == null ||
        videoHeight == null ||
        videoWidth <= 0 ||
        videoHeight <= 0) {
      _cancelWheelTouchScroll();
      return;
    }
    await _finishWheelTouchScroll(
      session: session,
      videoWidth: videoWidth,
      videoHeight: videoHeight,
    );
  }

  void _scheduleAdbScrollFallback({
    required double normalizedX,
    required double normalizedY,
    required double hScroll,
    required double vScroll,
  }) {
    _pendingAdbScrollX = normalizedX;
    _pendingAdbScrollY = normalizedY;
    _pendingAdbScrollH += hScroll;
    _pendingAdbScrollV += vScroll;
    _pendingAdbScrollStartedAt ??= DateTime.now();
    _adbScrollTimer?.cancel();
    _adbScrollTimer = Timer(_adbScrollDebounce, () {
      unawaited(_flushAdbScrollFallback());
    });
  }

  Future<void> _flushAdbScrollFallback() async {
    _adbScrollTimer?.cancel();
    _adbScrollTimer = null;

    final device = state.selectedDevice;
    final normalizedX = _pendingAdbScrollX;
    final normalizedY = _pendingAdbScrollY;
    final hScroll = _pendingAdbScrollH;
    final vScroll = _pendingAdbScrollV;
    final startedAt = _pendingAdbScrollStartedAt;
    _clearPendingAdbScroll();

    if (device == null || normalizedX == null || normalizedY == null) return;
    final dominantScroll = vScroll.abs() >= hScroll.abs()
        ? vScroll.abs()
        : hScroll.abs();
    if (dominantScroll <= 0 || !dominantScroll.isFinite) return;

    const edgeMargin = 0.08;
    final startX = normalizedX.clamp(edgeMargin, 1 - edgeMargin).toDouble();
    final startY = normalizedY.clamp(edgeMargin, 1 - edgeMargin).toDouble();
    final distance = (0.12 + (dominantScroll / 24).clamp(0.0, 1.0) * 0.30)
        .toDouble();
    final verticalDominant = vScroll.abs() >= hScroll.abs();
    final endX = verticalDominant
        ? startX
        : (startX + hScroll.sign * distance)
              .clamp(edgeMargin, 1 - edgeMargin)
              .toDouble();
    final endY = verticalDominant
        ? (startY + vScroll.sign * distance)
              .clamp(edgeMargin, 1 - edgeMargin)
              .toDouble()
        : startY;
    final duration = startedAt == null
        ? const Duration(milliseconds: 180)
        : _clampDuration(
            DateTime.now().difference(startedAt),
            min: const Duration(milliseconds: 120),
            max: const Duration(milliseconds: 450),
          );

    try {
      await DevicePreviewService(_paths).inputSwipe(
        device.id,
        transportId: device.transportId,
        screenSize: _cachedPreviewAdbInputScreenSize(device),
        startNormalizedX: startX,
        startNormalizedY: startY,
        endNormalizedX: endX,
        endNormalizedY: endY,
        duration: duration,
      );
    } catch (e) {
      if (_isAdbDeviceNotFoundError(e)) {
        await _restartPreviewAfterDeviceRefresh(
          device.id,
          unavailableMessage: 'Device disconnected or no longer available',
        );
        return;
      }
    }
  }

  Future<void> _restartPreviewAfterDeviceRefresh(
    String? expectedDeviceId, {
    required String unavailableMessage,
  }) async {
    await refreshDevices(syncPreview: false);
    final refreshedDevice = state.selectedDevice;
    if (expectedDeviceId != null &&
        refreshedDevice != null &&
        refreshedDevice.id == expectedDeviceId &&
        refreshedDevice.isAvailable) {
      state = state.copyWith(
        devicePreviewMode: DevicePreviewMode.idle,
        devicePreviewStreamUrl: null,
        devicePreviewNativeHost: null,
        devicePreviewNativePort: null,
        devicePreviewBackendName: null,
        devicePreviewRenderer: null,
        devicePreviewAspectRatio: null,
        devicePreviewVideoWidth: null,
        devicePreviewVideoHeight: null,
        selectedDevicePreviewBytes: null,
        isRefreshingDevicePreview: false,
        devicePreviewError: null,
        devicePreviewUpdatedAt: null,
      );
      _previewDeviceId = null;
      _previewDeviceTransportId = null;
      _startPreviewSession(refreshedDevice);
      return;
    }

    await _setPreviewUnavailable(unavailableMessage);
  }

  void _warmPreviewControlSocket(DevicePreviewStreamSession session) {
    if (!_shouldUsePreviewControl(session)) {
      return;
    }

    final canWarmImmediately = session.nativeStreamHost == null;
    if (!canWarmImmediately) {
      return;
    }

    unawaited(
      session.ensureControlConnected().catchError((_) {
        // The first touch will fall back if control is still unavailable.
      }),
    );
  }

  bool _shouldUsePreviewControl(DevicePreviewStreamSession session) {
    return !session.backendName.startsWith('screenrecord');
  }

  Future<void> _recoverFromScrcpyEncoderCrash(
    int sessionId,
    ConnectedDevice device, {
    required DevicePreviewRendererKind renderer,
  }) async {
    if (_isPreviewSessionStale(sessionId, device.id)) return;

    final action = _scrcpyRecoveryPlan.next(
      currentProfile: _previewQualityProfile,
      softwareEncoderPreferred: _softwareScrcpyPreferredDeviceIds.contains(
        device.id,
      ),
    );

    _previewQualityProfile = action.profile;
    _lastPreviewProfileChangeAt = DateTime.now();

    switch (action.kind) {
      case ScrcpyEncoderRecoveryKind.lowerProfile:
        if (action.videoEncoder ==
            ScrcpyEncoderRecoveryPlan.softwareAvcEncoder) {
          _softwareScrcpyPreferredDeviceIds.add(device.id);
        }
        await _startStreamingPreview(
          sessionId,
          device,
          renderer: renderer,
          videoEncoder: action.videoEncoder,
          displayRotation: _currentDisplayRotation,
        );
        return;
      case ScrcpyEncoderRecoveryKind.softwareEncoder:
        _softwareScrcpyPreferredDeviceIds.add(device.id);
        await _startStreamingPreview(
          sessionId,
          device,
          renderer: renderer,
          videoEncoder: action.videoEncoder,
          displayRotation: _currentDisplayRotation,
        );
        return;
      case ScrcpyEncoderRecoveryKind.screenrecordFallback:
        _screenrecordPreferredDeviceIds.add(device.id);
        await _switchPreviewToScreenrecordFallback(sessionId, device);
        return;
    }
  }

  void _applyPreviewStartupPreference(
    String? deviceId,
    DevicePreviewStartupPreference? preference,
  ) {
    _previewQualityProfile =
        preference?.profile ?? _coldStartPreviewQualityProfile;
    if (deviceId == null) {
      return;
    }

    if (preference?.videoEncoder ==
        ScrcpyEncoderRecoveryPlan.softwareAvcEncoder) {
      _softwareScrcpyPreferredDeviceIds.add(deviceId);
    } else {
      _softwareScrcpyPreferredDeviceIds.remove(deviceId);
    }

    if (preference?.forceScreenrecord ?? false) {
      _screenrecordPreferredDeviceIds.add(deviceId);
    } else {
      _screenrecordPreferredDeviceIds.remove(deviceId);
    }
  }

  Future<void> _savePreviewStartupPreference(
    ConnectedDevice device, {
    required DevicePreviewQualityProfile profile,
    required String? videoEncoder,
    required bool forceScreenrecord,
  }) async {
    try {
      await _previewStartupPreferences.write(
        device.id,
        DevicePreviewStartupPreference(
          profile: profile,
          videoEncoder: forceScreenrecord ? null : videoEncoder,
          forceScreenrecord: forceScreenrecord,
        ),
      );
    } catch (e, st) {
      developer.log(
        'Unable to save preview startup preference.',
        name: 'PhoneMirrorController',
        error: e,
        stackTrace: st,
      );
    }
  }

  void _rememberSuccessfulPreviewStartup(
    ConnectedDevice device,
    DevicePreviewStreamSession session, {
    required bool forceScreenrecord,
    required String? videoEncoder,
  }) {
    final resolvedForceScreenrecord =
        forceScreenrecord || session.backendName.startsWith('screenrecord');
    if (resolvedForceScreenrecord) {
      _screenrecordPreferredDeviceIds.add(device.id);
    } else {
      _screenrecordPreferredDeviceIds.remove(device.id);
    }
    if (videoEncoder == ScrcpyEncoderRecoveryPlan.softwareAvcEncoder) {
      _softwareScrcpyPreferredDeviceIds.add(device.id);
    } else if (!resolvedForceScreenrecord) {
      _softwareScrcpyPreferredDeviceIds.remove(device.id);
    }

    unawaited(
      _savePreviewStartupPreference(
        device,
        profile: _previewQualityProfile,
        videoEncoder: videoEncoder,
        forceScreenrecord: resolvedForceScreenrecord,
      ),
    );
  }

  String? _preferredScrcpyVideoEncoder(ConnectedDevice device) {
    return _softwareScrcpyPreferredDeviceIds.contains(device.id)
        ? ScrcpyEncoderRecoveryPlan.softwareAvcEncoder
        : null;
  }

  bool _shouldForceScreenrecord(ConnectedDevice device) {
    return _screenrecordPreferredDeviceIds.contains(device.id);
  }

  int get _currentDisplayRotation {
    return DevicePreviewDisplayRotation.fromTurns(state.rotationTurns);
  }

  bool get _isSoftwareScrcpyPreviewActive {
    return state.devicePreviewBackendName?.contains(
          'encoder:${ScrcpyEncoderRecoveryPlan.softwareAvcEncoder}',
        ) ??
        false;
  }

  bool _isPreviewSessionStale(int? sessionId, String? deviceId) {
    if (sessionId != null && sessionId != _previewSessionId) return true;
    final selectedDevice = state.selectedDevice;
    if (selectedDevice == null || !selectedDevice.isAvailable) return true;
    if (deviceId != null && selectedDevice.id != deviceId) return true;
    return false;
  }

  bool _isAdbDeviceNotFoundError(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('device not found') ||
        message.contains('no device with transport id') ||
        message.contains('no devices/emulators found') ||
        message.contains('device offline') ||
        message.contains('more than one device/emulator');
  }

  bool _isBenignPreviewSocketError(Object error) {
    final message = error.toString().toLowerCase();
    return error is SocketException &&
        (message.contains('connection reset by peer') ||
            message.contains('connection refused') ||
            message.contains('broken pipe'));
  }

  void _syncClipboardTextAfterControlTouch(DevicePreviewStreamSession session) {
    unawaited(
      Clipboard.getData('text/plain')
          .then((clipboard) => session.syncClipboardText(clipboard?.text))
          .catchError((_) {}),
    );
  }

  void _cachePreviewAdbInputScreenSize(
    ConnectedDevice device,
    DeviceScreenSize? size,
  ) {
    if (size == null || size.width <= 0 || size.height <= 0) {
      return;
    }
    _previewAdbInputDeviceId = device.id;
    _previewAdbInputTransportId = device.transportId;
    _previewAdbInputScreenSize = size;
  }

  DeviceScreenSize? _cachedPreviewAdbInputScreenSize(ConnectedDevice device) {
    if (_previewAdbInputDeviceId != device.id ||
        _previewAdbInputTransportId != device.transportId) {
      return null;
    }
    return _previewAdbInputScreenSize;
  }

  void _swapCachedPreviewAdbInputScreenSize(ConnectedDevice device) {
    if (_previewAdbInputDeviceId != device.id ||
        _previewAdbInputTransportId != device.transportId) {
      return;
    }

    final size = _previewAdbInputScreenSize;
    if (size == null) {
      return;
    }

    _previewAdbInputScreenSize = DeviceScreenSize(
      width: size.height,
      height: size.width,
    );
  }

  void _clearPreviewAdbInputScreenSize() {
    _previewAdbInputDeviceId = null;
    _previewAdbInputTransportId = null;
    _previewAdbInputScreenSize = null;
  }

  void _clearAdbPointerState() {
    _adbPointerDownAt = null;
    _adbPointerDownX = null;
    _adbPointerDownY = null;
    _adbPointerLastX = null;
    _adbPointerLastY = null;
    _previewPointerTransport = null;
  }

  void _cancelWheelTouchScroll() {
    _wheelTouchEndTimer?.cancel();
    _wheelTouchEndTimer = null;
    _lastWheelTouchMoveAt = null;
    _wheelTouchX = null;
    _wheelTouchY = null;
    _wheelTouchAnchorX = null;
    _wheelTouchAnchorY = null;
    _wheelTouchSession = null;
    _wheelTouchVideoWidth = null;
    _wheelTouchVideoHeight = null;
  }

  void _clearPendingAdbScroll() {
    _pendingAdbScrollStartedAt = null;
    _pendingAdbScrollX = null;
    _pendingAdbScrollY = null;
    _pendingAdbScrollH = 0;
    _pendingAdbScrollV = 0;
  }

  double _normalizedDistance(
    double startX,
    double startY,
    double endX,
    double endY,
  ) {
    final dx = endX - startX;
    final dy = endY - startY;
    return sqrt(dx * dx + dy * dy);
  }

  Duration _clampDuration(
    Duration value, {
    required Duration min,
    required Duration max,
  }) {
    if (value < min) return min;
    if (value > max) return max;
    return value;
  }

  DevicePreviewPointerPhase? _nativePointerPhase(String value) {
    return switch (value) {
      'down' => DevicePreviewPointerPhase.down,
      'move' => DevicePreviewPointerPhase.move,
      'up' => DevicePreviewPointerPhase.up,
      'cancel' => DevicePreviewPointerPhase.cancel,
      _ => null,
    };
  }
}

final phoneMirrorProvider =
    StateNotifierProvider<PhoneMirrorController, PhoneMirrorState>(
      (ref) => PhoneMirrorController(),
    );
