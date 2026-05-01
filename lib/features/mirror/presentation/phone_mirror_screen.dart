import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../runner/data/device_preview_service.dart';
import '../../runner/data/native_mirror_controller.dart';
import '../../runner/domain/preview_adaptation_policy.dart';
import 'phone_mirror_controller.dart';

class PhoneMirrorScreen extends ConsumerWidget {
  const PhoneMirrorScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(phoneMirrorProvider);
    final controller = ref.read(phoneMirrorProvider.notifier);

    return Scaffold(
      backgroundColor: _UiColors.canvas,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _RotationButton(
                    label: 'Left',
                    icon: Icons.rotate_left,
                    onPressed: state.isRotationRequestInFlight
                        ? null
                        : controller.rotateLeft,
                  ),
                  const SizedBox(width: 8),
                  _RotationButton(
                    label: 'Right',
                    icon: Icons.rotate_right,
                    onPressed: state.isRotationRequestInFlight
                        ? null
                        : controller.rotateRight,
                  ),
                ],
              ),
            ),
            Expanded(
              child: _PreviewStage(
                state: state,
                onPlaybackError: controller.fallbackDevicePreview,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RotationButton extends StatelessWidget {
  const _RotationButton({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: FilledButton.styleFrom(
        backgroundColor: _UiColors.surface,
        foregroundColor: _UiColors.ink,
        minimumSize: const Size(96, 36),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
    );
  }
}

class _PreviewStage extends StatelessWidget {
  const _PreviewStage({required this.state, required this.onPlaybackError});

  final PhoneMirrorState state;
  final ValueChanged<String> onPlaybackError;

  @override
  Widget build(BuildContext context) {
    final screenAspectRatio = state.devicePreviewAspectRatio;
    return ColoredBox(
      color: _UiColors.canvas,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 8, 22, 22),
        child: Center(
          child: _PreviewPhoneViewport(
            rotationTurns: state.rotationTurns,
            screenAspectRatio: screenAspectRatio,
            child: _PhonePreviewFrame(
              rotationTurns: state.rotationTurns,
              screenAspectRatio: screenAspectRatio,
              child: _DevicePreviewBody(
                state: state,
                onPlaybackError: onPlaybackError,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewPhoneViewport extends StatefulWidget {
  const _PreviewPhoneViewport({
    required this.rotationTurns,
    required this.screenAspectRatio,
    required this.child,
  });

  final double rotationTurns;
  final double? screenAspectRatio;
  final Widget child;

  @override
  State<_PreviewPhoneViewport> createState() => _PreviewPhoneViewportState();
}

class _PreviewPhoneViewportState extends State<_PreviewPhoneViewport>
    with SingleTickerProviderStateMixin {
  static const _rotationDuration = Duration(milliseconds: 280);
  late final AnimationController _rotationController;
  double _startTurns = 0;
  double _endTurns = 0;

  @override
  void initState() {
    super.initState();
    _startTurns = widget.rotationTurns;
    _endTurns = widget.rotationTurns;
    _rotationController = AnimationController(
      vsync: this,
      duration: _rotationDuration,
    )..value = 1;
  }

  @override
  void didUpdateWidget(covariant _PreviewPhoneViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.rotationTurns == oldWidget.rotationTurns) {
      return;
    }
    _startTurns = _animatedTurns;
    _endTurns =
        _startTurns +
        previewRotationAnimationDelta(_startTurns, widget.rotationTurns);
    _rotationController.forward(from: 0);
  }

  @override
  void dispose() {
    _rotationController.dispose();
    super.dispose();
  }

  double get _animatedTurns {
    final eased = Curves.easeInOutCubic.transform(_rotationController.value);
    return _startTurns + (_endTurns - _startTurns) * eased;
  }

  Size _rotatedBounds(Size baseSize, double turns) {
    final angle = turns * math.pi * 2;
    final sin = math.sin(angle).abs();
    final cos = math.cos(angle).abs();
    return Size(
      baseSize.width * cos + baseSize.height * sin,
      baseSize.width * sin + baseSize.height * cos,
    );
  }

  @override
  Widget build(BuildContext context) {
    final baseSize = _PreviewMetrics.phoneCanvasSizeFor(
      widget.screenAspectRatio,
    );

    return ClipRect(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: AnimatedBuilder(
            animation: _rotationController,
            child: widget.child,
            builder: (context, child) {
              final turns = _animatedTurns;
              final viewportSize = _rotatedBounds(baseSize, turns);

              return FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                  width: viewportSize.width,
                  height: viewportSize.height,
                  child: OverflowBox(
                    minWidth: baseSize.width,
                    maxWidth: baseSize.width,
                    minHeight: baseSize.height,
                    maxHeight: baseSize.height,
                    child: Transform.rotate(
                      angle: turns * math.pi * 2,
                      child: child,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

double previewRotationAnimationDelta(double fromTurns, double toTurns) {
  if (!fromTurns.isFinite || !toTurns.isFinite) {
    return toTurns - fromTurns;
  }

  var delta = (toTurns - fromTurns).remainder(1);
  if (delta < -0.5) {
    delta += 1;
  } else if (delta > 0.5) {
    delta -= 1;
  }
  return delta;
}

class _PhonePreviewFrame extends StatelessWidget {
  const _PhonePreviewFrame({
    required this.rotationTurns,
    required this.screenAspectRatio,
    required this.child,
  });

  final double rotationTurns;
  final double? screenAspectRatio;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final canvasSize = _PreviewMetrics.phoneCanvasSizeFor(screenAspectRatio);

    return AspectRatio(
      aspectRatio: canvasSize.width / canvasSize.height,
      child: Container(
        decoration: BoxDecoration(
          color: _UiColors.phoneShell,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: _UiColors.lineStrong),
          boxShadow: const [
            BoxShadow(
              color: Colors.black45,
              blurRadius: 26,
              offset: Offset(0, 12),
            ),
          ],
        ),
        padding: _PreviewMetrics.phonePadding,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: DecoratedBox(
            decoration: const BoxDecoration(color: Colors.black),
            child: _PreviewContentRotation(
              rotationTurns: rotationTurns,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewContentRotation extends StatelessWidget {
  const _PreviewContentRotation({
    required this.rotationTurns,
    required this.child,
  });

  final double rotationTurns;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final quarterTurns = _normalizedQuarterTurns(rotationTurns);
    if (quarterTurns == 0) {
      return child;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (!size.width.isFinite ||
            !size.height.isFinite ||
            size.width <= 0 ||
            size.height <= 0) {
          return child;
        }

        final swapsAxes = quarterTurns.isOdd;
        final childSize = swapsAxes
            ? Size(size.height, size.width)
            : Size(size.width, size.height);

        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.center,
            minWidth: childSize.width,
            maxWidth: childSize.width,
            minHeight: childSize.height,
            maxHeight: childSize.height,
            child: Transform.rotate(
              angle: -quarterTurns * math.pi / 2,
              child: SizedBox(
                width: childSize.width,
                height: childSize.height,
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }

  int _normalizedQuarterTurns(double turns) {
    final raw = (turns * 4).round();
    return raw.remainder(4) < 0 ? raw.remainder(4) + 4 : raw.remainder(4);
  }
}

class _DevicePreviewBody extends StatefulWidget {
  const _DevicePreviewBody({
    required this.state,
    required this.onPlaybackError,
  });

  final PhoneMirrorState state;
  final ValueChanged<String> onPlaybackError;

  @override
  State<_DevicePreviewBody> createState() => _DevicePreviewBodyState();
}

class _DevicePreviewBodyState extends State<_DevicePreviewBody> {
  String? _activePreviewIdentity;
  var _hasPresentedFrame = false;

  @override
  void initState() {
    super.initState();
    _activePreviewIdentity = _startupPreviewIdentity(widget.state);
  }

  @override
  void didUpdateWidget(covariant _DevicePreviewBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextIdentity = _startupPreviewIdentity(widget.state);
    if (nextIdentity == _activePreviewIdentity) {
      return;
    }
    _activePreviewIdentity = nextIdentity;
    _hasPresentedFrame = false;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildPreviewContent(context),
        _PreviewStartupOverlay(visible: _shouldShowStartupOverlay),
      ],
    );
  }

  Widget _buildPreviewContent(BuildContext context) {
    final state = widget.state;
    if (state.selectedDevice == null && state.selectedDeviceId == null) {
      return _DevicePreviewPlaceholder(
        icon: state.isRefreshingDevices
            ? Icons.smartphone_outlined
            : Icons.warning_amber_rounded,
        title: state.isRefreshingDevices ? 'Searching' : 'No device',
        subtitle:
            state.deviceError ??
            'ADB did not report an available Android target.',
        showSpinner: state.isRefreshingDevices,
      );
    }

    final streamUrl = state.devicePreviewStreamUrl;
    final nativeHost = state.devicePreviewNativeHost;
    final nativePort = state.devicePreviewNativePort;
    final renderer = state.devicePreviewRenderer;
    final screenshot = state.selectedDevicePreviewBytes;
    if (state.devicePreviewMode == DevicePreviewMode.streaming) {
      final previewIdentity = _activePreviewIdentity;
      Widget? livePreview;
      if (renderer == DevicePreviewRendererKind.nativeDirect &&
          NativeMirrorController.isSupported &&
          nativeHost != null &&
          nativePort != null) {
        livePreview = _PreviewPointerSurface(
          aspectRatio: state.devicePreviewAspectRatio,
          videoWidth: state.devicePreviewVideoWidth,
          videoHeight: state.devicePreviewVideoHeight,
          child: _NativeDevicePreview(
            host: nativeHost,
            port: nativePort,
            backendName: state.devicePreviewBackendName ?? 'scrcpy',
            videoWidth: state.devicePreviewVideoWidth,
            videoHeight: state.devicePreviewVideoHeight,
            onPlaybackError: widget.onPlaybackError,
            onFirstFrame: () => _markPreviewFramePresented(previewIdentity),
          ),
        );
      } else if (streamUrl != null) {
        livePreview = _PreviewPointerSurface(
          aspectRatio: state.devicePreviewAspectRatio,
          videoWidth: state.devicePreviewVideoWidth,
          videoHeight: state.devicePreviewVideoHeight,
          child: _StreamingDevicePreview(
            url: streamUrl,
            onPlaybackError: widget.onPlaybackError,
            onFirstFrame: () => _markPreviewFramePresented(previewIdentity),
          ),
        );
      }

      if (livePreview != null) {
        if (screenshot != null && !_hasPresentedFrame) {
          return Stack(
            fit: StackFit.expand,
            children: [
              _buildScreenshotPreview(context, screenshot),
              IgnorePointer(child: Opacity(opacity: 0, child: livePreview)),
            ],
          );
        }
        return livePreview;
      }
    }

    if (screenshot != null) {
      return _buildScreenshotPreview(context, screenshot);
    }

    if (state.devicePreviewMode == DevicePreviewMode.starting) {
      return const ColoredBox(color: Colors.black);
    }

    if (state.devicePreviewError != null) {
      return _DevicePreviewPlaceholder(
        icon: Icons.warning_amber_rounded,
        title: 'Preview unavailable',
        subtitle: state.devicePreviewError!,
      );
    }

    if (state.isRefreshingDevicePreview) {
      return const _DevicePreviewPlaceholder(
        icon: Icons.smartphone_outlined,
        title: 'Loading preview',
        subtitle: 'Fetching the current device screen.',
        showSpinner: true,
      );
    }

    return const _DevicePreviewPlaceholder(
      icon: Icons.smartphone_outlined,
      title: 'No preview yet',
      subtitle: 'Waiting for device preview.',
    );
  }

  bool get _shouldShowStartupOverlay {
    final state = widget.state;
    if (state.hasStartupBridgeFrame) {
      return false;
    }
    if (state.devicePreviewMode == DevicePreviewMode.starting) {
      return true;
    }
    if (state.devicePreviewMode != DevicePreviewMode.streaming) {
      return false;
    }
    return _activePreviewIdentity != null && !_hasPresentedFrame;
  }

  String? _startupPreviewIdentity(PhoneMirrorState state) {
    if (state.devicePreviewMode == DevicePreviewMode.starting) {
      return 'starting:${state.selectedDeviceId ?? ''}';
    }
    if (state.devicePreviewMode != DevicePreviewMode.streaming) {
      return null;
    }

    final nativeHost = state.devicePreviewNativeHost;
    final nativePort = state.devicePreviewNativePort;
    if (state.devicePreviewRenderer == DevicePreviewRendererKind.nativeDirect &&
        NativeMirrorController.isSupported &&
        nativeHost != null &&
        nativePort != null) {
      return [
        'native',
        nativeHost,
        nativePort,
        state.devicePreviewBackendName ?? '',
      ].join(':');
    }

    final streamUrl = state.devicePreviewStreamUrl;
    if (streamUrl != null) {
      return 'stream:$streamUrl';
    }

    return null;
  }

  Widget _buildScreenshotPreview(BuildContext context, Uint8List screenshot) {
    return _PreviewPointerSurface(
      aspectRatio: widget.state.devicePreviewAspectRatio,
      videoWidth: widget.state.devicePreviewVideoWidth,
      videoHeight: widget.state.devicePreviewVideoHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cacheWidth =
              (constraints.maxWidth * MediaQuery.of(context).devicePixelRatio)
                  .round();
          return Image.memory(
            screenshot,
            gaplessPlayback: true,
            fit: BoxFit.contain,
            cacheWidth: cacheWidth > 0 ? cacheWidth : null,
            filterQuality: FilterQuality.low,
          );
        },
      ),
    );
  }

  void _markPreviewFramePresented(String? previewIdentity) {
    if (!mounted ||
        previewIdentity == null ||
        previewIdentity != _activePreviewIdentity ||
        _hasPresentedFrame) {
      return;
    }
    setState(() {
      _hasPresentedFrame = true;
    });
  }
}

class _PreviewPointerSurface extends ConsumerWidget {
  const _PreviewPointerSurface({
    required this.child,
    required this.aspectRatio,
    required this.videoWidth,
    required this.videoHeight,
  });

  final Widget child;
  final double? aspectRatio;
  final int? videoWidth;
  final int? videoHeight;

  void _sendPointer(
    BuildContext context,
    WidgetRef ref,
    PointerEvent event,
    DevicePreviewPointerPhase phase,
  ) {
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return;
    }
    final local = renderObject.globalToLocal(event.position);
    final size = renderObject.size;
    if (size.width <= 0 || size.height <= 0) {
      return;
    }

    final hit = _contentHit(size, local);
    if (hit == null) {
      if (phase == DevicePreviewPointerPhase.up ||
          phase == DevicePreviewPointerPhase.cancel) {
        unawaited(
          ref
              .read(phoneMirrorProvider.notifier)
              .handlePreviewPointer(
                phase: DevicePreviewPointerPhase.cancel,
                normalizedX: 0,
                normalizedY: 0,
                videoWidth: 0,
                videoHeight: 0,
              ),
        );
      }
      return;
    }

    unawaited(
      ref
          .read(phoneMirrorProvider.notifier)
          .handlePreviewPointer(
            phase: phase,
            normalizedX: hit.normalized.dx,
            normalizedY: hit.normalized.dy,
            videoWidth: hit.videoWidth,
            videoHeight: hit.videoHeight,
          ),
    );
  }

  void _sendScroll(
    BuildContext context,
    WidgetRef ref,
    PointerSignalEvent event,
  ) {
    if (event is! PointerScrollEvent) {
      return;
    }
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return;
    }
    final local = renderObject.globalToLocal(event.position);
    final size = renderObject.size;
    if (size.width <= 0 || size.height <= 0) {
      return;
    }

    final hit = _contentHit(size, local);
    if (hit == null) {
      return;
    }
    final hScroll = _scrollAxisFromDelta(event.scrollDelta.dx);
    final vScroll = -_scrollAxisFromDelta(event.scrollDelta.dy);
    if (hScroll == 0 && vScroll == 0) {
      return;
    }

    unawaited(
      ref
          .read(phoneMirrorProvider.notifier)
          .handlePreviewScroll(
            normalizedX: hit.normalized.dx,
            normalizedY: hit.normalized.dy,
            hScroll: hScroll,
            vScroll: vScroll,
            videoWidth: hit.videoWidth,
            videoHeight: hit.videoHeight,
          ),
    );
  }

  _PreviewContentHit? _contentHit(Size targetSize, Offset localPoint) {
    final contentAspectRatio = _contentAspectRatio();
    final fitted = applyBoxFit(
      BoxFit.contain,
      Size(contentAspectRatio, 1),
      targetSize,
    ).destination;
    final rect = Alignment.center.inscribe(fitted, Offset.zero & targetSize);
    if (!rect.contains(localPoint)) {
      return null;
    }
    return _PreviewContentHit(
      normalized: Offset(
        ((localPoint.dx - rect.left) / rect.width).clamp(0.0, 1.0).toDouble(),
        ((localPoint.dy - rect.top) / rect.height).clamp(0.0, 1.0).toDouble(),
      ),
      videoWidth: _validVideoDimension(videoWidth),
      videoHeight: _validVideoDimension(videoHeight),
    );
  }

  int _validVideoDimension(int? value) {
    if (value == null || value <= 0) return 0;
    return value;
  }

  double _contentAspectRatio() {
    final validVideoWidth = _validVideoDimension(videoWidth);
    final validVideoHeight = _validVideoDimension(videoHeight);
    if (validVideoWidth > 0 && validVideoHeight > 0) {
      return validVideoWidth / validVideoHeight;
    }
    return _PreviewMetrics.resolveScreenAspectRatio(aspectRatio);
  }

  double _scrollAxisFromDelta(double delta) {
    if (!delta.isFinite || delta == 0) return 0;
    final magnitude = (delta.abs() / 60).clamp(0.25, 16.0).toDouble();
    return delta.isNegative ? -magnitude : magnitude;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) =>
          _sendPointer(context, ref, event, DevicePreviewPointerPhase.down),
      onPointerMove: (event) =>
          _sendPointer(context, ref, event, DevicePreviewPointerPhase.move),
      onPointerUp: (event) =>
          _sendPointer(context, ref, event, DevicePreviewPointerPhase.up),
      onPointerCancel: (event) =>
          _sendPointer(context, ref, event, DevicePreviewPointerPhase.cancel),
      onPointerSignal: (event) => _sendScroll(context, ref, event),
      child: child,
    );
  }
}

class _PreviewContentHit {
  const _PreviewContentHit({
    required this.normalized,
    required this.videoWidth,
    required this.videoHeight,
  });

  final Offset normalized;
  final int videoWidth;
  final int videoHeight;
}

class _NativeDevicePreview extends ConsumerStatefulWidget {
  const _NativeDevicePreview({
    required this.host,
    required this.port,
    required this.backendName,
    required this.videoWidth,
    required this.videoHeight,
    required this.onPlaybackError,
    required this.onFirstFrame,
  });

  final String host;
  final int port;
  final String backendName;
  final int? videoWidth;
  final int? videoHeight;
  final ValueChanged<String> onPlaybackError;
  final VoidCallback onFirstFrame;

  @override
  ConsumerState<_NativeDevicePreview> createState() =>
      _NativeDevicePreviewState();
}

class _NativeDevicePreviewState extends ConsumerState<_NativeDevicePreview> {
  final _controller = NativeMirrorController();
  final _adaptationPolicy = PreviewAdaptationPolicy();
  Timer? _statsTimer;
  int? _textureId;
  var _usePlatformViewFallback = false;
  var _startToken = 0;
  var _reportedError = false;
  var _hasPresentedFrame = false;

  @override
  void initState() {
    super.initState();
    _startTexturePreview();
  }

  @override
  void didUpdateWidget(covariant _NativeDevicePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.host == widget.host &&
        oldWidget.port == widget.port &&
        oldWidget.backendName == widget.backendName) {
      return;
    }
    _restartTexturePreview();
  }

  @override
  void dispose() {
    _startToken++;
    _statsTimer?.cancel();
    final textureId = _textureId;
    if (textureId != null) {
      unawaited(_controller.stopTexture(textureId));
    }
    super.dispose();
  }

  void _restartTexturePreview() {
    _statsTimer?.cancel();
    final textureId = _textureId;
    _textureId = null;
    if (textureId != null) {
      unawaited(_controller.stopTexture(textureId));
    }
    _adaptationPolicy.reset();
    _reportedError = false;
    _hasPresentedFrame = false;
    _usePlatformViewFallback = false;
    _startTexturePreview();
  }

  void _startTexturePreview() {
    final token = ++_startToken;
    _reportedError = false;
    _hasPresentedFrame = false;
    _usePlatformViewFallback = false;
    _adaptationPolicy.reset();
    unawaited(_openTexturePreview(token));
  }

  Future<void> _openTexturePreview(int token) async {
    try {
      final textureId = await _controller.startTexture(
        host: widget.host,
        port: widget.port,
        backendName: widget.backendName,
        rawStream: true,
        videoWidth: widget.videoWidth ?? 0,
        videoHeight: widget.videoHeight ?? 0,
      );
      if (!mounted || token != _startToken) {
        await _controller.stopTexture(textureId);
        return;
      }
      setState(() {
        _textureId = textureId;
      });
      _startStatsPolling(
        id: textureId,
        token: token,
        source: _NativePreviewStatsSource.texture,
      );
    } catch (e) {
      if (e is MissingPluginException) {
        if (!mounted || token != _startToken) return;
        setState(() {
          _usePlatformViewFallback = true;
        });
        return;
      }
      if (!mounted || token != _startToken || _reportedError) return;
      _reportedError = true;
      widget.onPlaybackError('Native preview failed: $e');
    }
  }

  void _handlePlatformViewCreated(int viewId) {
    _startStatsPolling(
      id: viewId,
      token: _startToken,
      source: _NativePreviewStatsSource.platformView,
    );
  }

  void _startStatsPolling({
    required int id,
    required int token,
    required _NativePreviewStatsSource source,
  }) {
    _statsTimer?.cancel();
    Future<void> poll() async {
      try {
        final stats = switch (source) {
          _NativePreviewStatsSource.texture =>
            await _controller.getTextureStats(id),
          _NativePreviewStatsSource.platformView => await _controller.getStats(
            id,
          ),
        };
        if (!mounted || token != _startToken) return;
        if (!_reportedError &&
            stats.lastError != null &&
            stats.lastError!.isNotEmpty) {
          _reportedError = true;
          widget.onPlaybackError('Native preview failed: ${stats.lastError!}');
          return;
        }
        final hasPresentedFrame = stats.presentedFrames > 0;
        if (!_hasPresentedFrame && hasPresentedFrame) {
          _hasPresentedFrame = true;
          widget.onFirstFrame();
        }
        if (!hasPresentedFrame) {
          return;
        }
        final decision = _adaptationPolicy.observe(
          packetFps: stats.packetFps,
          displayFps: stats.displayFps,
          now: DateTime.now(),
        );
        if (decision == PreviewAdaptationDecision.lowerProfile) {
          ref
              .read(phoneMirrorProvider.notifier)
              .requestLowerLatencyPreviewProfile();
        }
      } catch (e) {
        if (_reportedError) return;
        _reportedError = true;
        widget.onPlaybackError('Native preview stats failed: $e');
      }
    }

    unawaited(poll());
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(poll());
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_usePlatformViewFallback) {
      return AppKitView(
        key: ValueKey(
          '${widget.host}:${widget.port}:${widget.backendName}:fallback',
        ),
        viewType: NativeMirrorController.platformViewType,
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
        layoutDirection: TextDirection.ltr,
        creationParams: <String, dynamic>{
          'host': widget.host,
          'port': widget.port,
          'backendName': widget.backendName,
          'rawStream': true,
          'videoWidth': widget.videoWidth ?? 0,
          'videoHeight': widget.videoHeight ?? 0,
          'capturePointers': false,
        },
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: _handlePlatformViewCreated,
      );
    }

    final textureId = _textureId;
    if (textureId == null) {
      return const ColoredBox(color: Colors.black);
    }
    return Texture(textureId: textureId);
  }
}

enum _NativePreviewStatsSource { texture, platformView }

class _StreamingDevicePreview extends StatefulWidget {
  const _StreamingDevicePreview({
    required this.url,
    required this.onPlaybackError,
    required this.onFirstFrame,
  });

  final String url;
  final ValueChanged<String> onPlaybackError;
  final VoidCallback onFirstFrame;

  @override
  State<_StreamingDevicePreview> createState() =>
      _StreamingDevicePreviewState();
}

class _StreamingDevicePreviewState extends State<_StreamingDevicePreview> {
  late final Player _player;
  late final VideoController _controller;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<int?>? _widthSub;
  var _reportedError = false;
  var _hasVideoFrame = false;
  var _openToken = 0;

  @override
  void initState() {
    super.initState();
    _player = Player(
      configuration: PlayerConfiguration(bufferSize: 8 * 1024, muted: true),
    );
    _controller = VideoController(_player);
    _errorSub = _player.stream.error.listen(_handlePlaybackError);
    _widthSub = _player.stream.width.listen((width) {
      if (!mounted) return;
      if (!_hasVideoFrame && width != null && width > 0) {
        _hasVideoFrame = true;
        widget.onFirstFrame();
      }
    });
    _open();
  }

  @override
  void didUpdateWidget(covariant _StreamingDevicePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url == widget.url) return;
    _reportedError = false;
    _hasVideoFrame = false;
    _open();
  }

  @override
  void dispose() {
    unawaited(_errorSub?.cancel());
    unawaited(_widthSub?.cancel());
    unawaited(_player.dispose());
    super.dispose();
  }

  void _open() {
    final token = ++_openToken;
    final url = widget.url;
    unawaited(_openLowLatency(url, token));
  }

  Future<void> _openLowLatency(String url, int token) async {
    try {
      await _configureLowLatencyPlayback();
      if (!mounted || token != _openToken) return;
      await _player.open(Media(url), play: true);
    } catch (e) {
      if (!mounted || token != _openToken) return;
      _handlePlaybackError(e.toString());
    }
  }

  Future<void> _configureLowLatencyPlayback() async {
    final platform = _player.platform;
    if (platform == null) return;

    final settings = <String, String>{
      'vo': 'gpu-next',
      'gpu-api': 'metal',
      'hwdec': 'videotoolbox',
      'profile': 'low-latency',
      'cache': 'no',
      'cache-on-disk': 'no',
      'demuxer-thread': 'no',
      'demuxer-cache-wait': 'no',
      'demuxer-readahead-secs': '0',
      'demuxer-max-bytes': '65536',
      'demuxer-max-back-bytes': '0',
      'stream-buffer-size': '4096',
      'untimed': 'yes',
      'correct-pts': 'no',
      'video-sync': 'display-desync',
      'interpolation': 'no',
      'framedrop': 'vo',
      'video-latency-hacks': 'yes',
      'vd-lavc-fast': 'yes',
      'vd-lavc-skiploopfilter': 'all',
      'vd-lavc-skipidct': 'all',
      'vd-queue-enable': 'no',
      'opengl-swapinterval': '0',
      'audio': 'no',
      'container-fps-override': '120',
      'vd-lavc-threads': '1',
      'demuxer-lavf-o': [
        'fflags=+nobuffer',
        'flags=low_delay',
        'probesize=32',
        'analyzeduration=0',
        'strict=experimental',
        'allowed_extensions=ALL',
        'protocol_whitelist=[http,tcp,tls,file,data,crypto]',
      ].join(','),
    };

    for (final entry in settings.entries) {
      try {
        await (platform as dynamic).setProperty(entry.key, entry.value);
      } catch (_) {}
    }
  }

  void _handlePlaybackError(String message) {
    if (_reportedError) return;
    _reportedError = true;
    widget.onPlaybackError(message);
  }

  @override
  Widget build(BuildContext context) {
    return Video(
      controller: _controller,
      fit: BoxFit.contain,
      fill: Colors.black,
      controls: NoVideoControls,
      wakelock: false,
      pauseUponEnteringBackgroundMode: false,
    );
  }
}

class _PreviewStartupOverlay extends StatelessWidget {
  const _PreviewStartupOverlay({required this.visible});

  final bool visible;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: const ColoredBox(
          color: Colors.black,
          child: _DevicePreviewPlaceholder(
            icon: Icons.smartphone_outlined,
            title: 'Starting preview',
            subtitle: 'Opening low-latency video stream.',
            showSpinner: true,
          ),
        ),
      ),
    );
  }
}

class _DevicePreviewPlaceholder extends StatelessWidget {
  const _DevicePreviewPlaceholder({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.showSpinner = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool showSpinner;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (showSpinner)
            const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: _UiColors.accent,
              ),
            )
          else
            Icon(icon, size: 30, color: _UiColors.inkMuted),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: _UiColors.ink,
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: _UiColors.inkMuted,
              fontSize: 12,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

abstract final class _PreviewMetrics {
  static const double phoneCanvasWidth = 360;
  static const EdgeInsets phonePadding = EdgeInsets.symmetric(
    horizontal: 10,
    vertical: 8,
  );

  static Size phoneCanvasSizeFor(double? screenAspectRatio) {
    final aspectRatio = resolveScreenAspectRatio(screenAspectRatio);
    final screenWidth = phoneCanvasWidth - phonePadding.horizontal;
    final screenHeight = screenWidth / aspectRatio;
    return Size(phoneCanvasWidth, screenHeight + phonePadding.vertical);
  }

  static double resolveScreenAspectRatio(double? value) {
    if (value == null || !value.isFinite || value <= 0) {
      return 9 / 19.5;
    }
    return value;
  }
}

abstract final class _UiColors {
  static const canvas = Color(0xFF0B0D0F);
  static const surface = Color(0xFF1D2327);
  static const lineStrong = Color(0xFF3A464D);
  static const phoneShell = Color(0xFF181B1E);
  static const ink = Color(0xFFE7ECEF);
  static const inkMuted = Color(0xFF9AA6AD);
  static const accent = Color(0xFF4EC6B8);
}
