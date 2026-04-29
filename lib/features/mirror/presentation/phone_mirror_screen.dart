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
import '../../runner/domain/connected_device.dart';
import '../../runner/domain/preview_adaptation_policy.dart';
import 'phone_mirror_controller.dart';

class PhoneMirrorScreen extends ConsumerWidget {
  const PhoneMirrorScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(phoneMirrorProvider);
    final controller = ref.read(phoneMirrorProvider.notifier);

    return Scaffold(
      backgroundColor: _UiColors.bg,
      body: Row(
        children: [
          SizedBox(
            width: 320,
            child: _DeviceSidebar(
              state: state,
              onRefresh: () => controller.refreshDevices(),
              onSelectDevice: controller.selectDevice,
            ),
          ),
          const VerticalDivider(width: 1, color: _UiColors.line),
          Expanded(
            child: Column(
              children: [
                _PreviewToolbar(
                  state: state,
                  onRefresh: () => controller.refreshDevices(),
                  onRetry: controller.retryPreview,
                  onRotateLeft: controller.rotateLeft,
                  onRotateRight: controller.rotateRight,
                  onFloat: () => unawaited(controller.openFloatingPreview()),
                ),
                const Divider(height: 1, color: _UiColors.line),
                Expanded(
                  child: _PreviewStage(
                    state: state,
                    onPlaybackError: controller.fallbackDevicePreview,
                    onRetry: controller.retryPreview,
                  ),
                ),
                if (state.messages.isNotEmpty)
                  _MessageStrip(messages: state.messages),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceSidebar extends StatelessWidget {
  const _DeviceSidebar({
    required this.state,
    required this.onRefresh,
    required this.onSelectDevice,
  });

  final PhoneMirrorState state;
  final VoidCallback onRefresh;
  final ValueChanged<String> onSelectDevice;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _UiColors.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 14, 14),
            child: Row(
              children: [
                const Icon(Icons.phone_android, color: _UiColors.accent),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Phone Mirror',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _UiColors.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Tooltip(
                  message: 'Refresh devices',
                  child: IconButton(
                    onPressed: state.isRefreshingDevices ? null : onRefresh,
                    icon: state.isRefreshingDevices
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: _UiColors.accent,
                            ),
                          )
                        : const Icon(Icons.refresh),
                  ),
                ),
              ],
            ),
          ),
          if (state.deviceError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: _InlineIssue(text: state.deviceError!),
            ),
          Expanded(
            child: state.devices.isEmpty
                ? const _EmptyDevices()
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                    itemBuilder: (context, index) {
                      final device = state.devices[index];
                      return _DeviceTile(
                        device: device,
                        selected: state.selectedDeviceId == device.id,
                        onTap: device.isAvailable
                            ? () => onSelectDevice(device.id)
                            : null,
                      );
                    },
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemCount: state.devices.length,
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: Text(
              'ADB: ANDROID_HOME, ANDROID_SDK_ROOT, or PATH',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _UiColors.inkMuted.withValues(alpha: 0.75),
                fontSize: 12,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    required this.device,
    required this.selected,
    required this.onTap,
  });

  final ConnectedDevice device;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? _UiColors.accent : _UiColors.line;
    return Material(
      color: selected ? _UiColors.selected : _UiColors.surface,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minHeight: 76),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(color: color),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(
                device.isEmulator ? Icons.developer_board : Icons.smartphone,
                color: device.isAvailable ? _UiColors.ink : _UiColors.inkMuted,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      device.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: device.isAvailable
                            ? _UiColors.ink
                            : _UiColors.inkMuted,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      device.id,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _UiColors.inkMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _StatusPill(device.statusLabel, available: device.isAvailable),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewToolbar extends StatelessWidget {
  const _PreviewToolbar({
    required this.state,
    required this.onRefresh,
    required this.onRetry,
    required this.onRotateLeft,
    required this.onRotateRight,
    required this.onFloat,
  });

  final PhoneMirrorState state;
  final VoidCallback onRefresh;
  final VoidCallback onRetry;
  final VoidCallback onRotateLeft;
  final VoidCallback onRotateRight;
  final VoidCallback onFloat;

  @override
  Widget build(BuildContext context) {
    final deviceLabel =
        state.selectedDevice?.name ?? state.selectedDeviceId ?? 'No device';
    final backend = state.devicePreviewBackendName ?? _modeLabel(state);
    final canFloat =
        state.devicePreviewNativeHost != null &&
        state.devicePreviewNativePort != null &&
        !state.isPreviewDetached;

    return Container(
      height: 64,
      color: _UiColors.bg,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  deviceLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _UiColors.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  backend,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _UiColors.inkMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          if (state.isRefreshingDevicePreview ||
              state.devicePreviewMode == DevicePreviewMode.starting)
            const Padding(
              padding: EdgeInsets.only(right: 10),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: _UiColors.accent,
                ),
              ),
            ),
          _ToolbarIcon(
            tooltip: 'Refresh devices',
            icon: Icons.refresh,
            onPressed: onRefresh,
          ),
          _ToolbarIcon(
            tooltip: 'Retry preview',
            icon: Icons.replay,
            onPressed: state.selectedDevice == null ? null : onRetry,
          ),
          const SizedBox(width: 8),
          _ToolbarIcon(
            tooltip: 'Rotate left',
            icon: Icons.rotate_left,
            onPressed: state.selectedDevice == null ? null : onRotateLeft,
          ),
          _ToolbarIcon(
            tooltip: 'Rotate right',
            icon: Icons.rotate_right,
            onPressed: state.selectedDevice == null ? null : onRotateRight,
          ),
          const SizedBox(width: 8),
          _ToolbarIcon(
            tooltip: 'Float preview',
            icon: Icons.open_in_new,
            onPressed: canFloat ? onFloat : null,
          ),
        ],
      ),
    );
  }

  String _modeLabel(PhoneMirrorState state) {
    return switch (state.devicePreviewMode) {
      DevicePreviewMode.idle => 'idle',
      DevicePreviewMode.starting => 'starting',
      DevicePreviewMode.streaming => 'streaming',
      DevicePreviewMode.fallbackScreenshot => 'screenshot',
      DevicePreviewMode.unavailable => 'unavailable',
    };
  }
}

class _PreviewStage extends StatelessWidget {
  const _PreviewStage({
    required this.state,
    required this.onPlaybackError,
    required this.onRetry,
  });

  final PhoneMirrorState state;
  final ValueChanged<String> onPlaybackError;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final screenAspectRatio = state.devicePreviewAspectRatio;
    return ColoredBox(
      color: _UiColors.canvas,
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Center(
          child: _PreviewPhoneViewport(
            rotationTurns: state.rotationTurns,
            screenAspectRatio: screenAspectRatio,
            child: _PhonePreviewFrame(
              screenAspectRatio: screenAspectRatio,
              child: _DevicePreviewBody(
                state: state,
                onPlaybackError: onPlaybackError,
                onRetry: onRetry,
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
    _endTurns = widget.rotationTurns;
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

class _PhonePreviewFrame extends StatelessWidget {
  const _PhonePreviewFrame({
    required this.screenAspectRatio,
    required this.child,
  });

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
            child: child,
          ),
        ),
      ),
    );
  }
}

class _DevicePreviewBody extends StatelessWidget {
  const _DevicePreviewBody({
    required this.state,
    required this.onPlaybackError,
    required this.onRetry,
  });

  final PhoneMirrorState state;
  final ValueChanged<String> onPlaybackError;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (state.selectedDevice == null && state.selectedDeviceId == null) {
      return const _DevicePreviewPlaceholder(
        icon: Icons.smartphone_outlined,
        title: 'No device',
        subtitle: 'ADB did not report an available Android target.',
      );
    }

    if (state.isPreviewDetached) {
      return const _DevicePreviewPlaceholder(
        icon: Icons.open_in_new,
        title: 'Floating',
        subtitle: 'Preview is open in a separate macOS window.',
      );
    }

    final streamUrl = state.devicePreviewStreamUrl;
    final nativeHost = state.devicePreviewNativeHost;
    final nativePort = state.devicePreviewNativePort;
    final renderer = state.devicePreviewRenderer;
    if (state.devicePreviewMode == DevicePreviewMode.streaming) {
      if (renderer == DevicePreviewRendererKind.nativeDirect &&
          NativeMirrorController.isSupported &&
          nativeHost != null &&
          nativePort != null) {
        return _PreviewPointerSurface(
          aspectRatio: state.devicePreviewAspectRatio,
          videoWidth: state.devicePreviewVideoWidth,
          videoHeight: state.devicePreviewVideoHeight,
          child: _NativeDevicePreview(
            host: nativeHost,
            port: nativePort,
            backendName: state.devicePreviewBackendName ?? 'scrcpy',
            videoWidth: state.devicePreviewVideoWidth,
            videoHeight: state.devicePreviewVideoHeight,
            onPlaybackError: onPlaybackError,
          ),
        );
      }
      if (streamUrl != null) {
        return _PreviewPointerSurface(
          aspectRatio: state.devicePreviewAspectRatio,
          videoWidth: state.devicePreviewVideoWidth,
          videoHeight: state.devicePreviewVideoHeight,
          child: _StreamingDevicePreview(
            url: streamUrl,
            onPlaybackError: onPlaybackError,
          ),
        );
      }
    }

    final screenshot = state.selectedDevicePreviewBytes;
    if (screenshot != null) {
      return _PreviewPointerSurface(
        aspectRatio: state.devicePreviewAspectRatio,
        videoWidth: state.devicePreviewVideoWidth,
        videoHeight: state.devicePreviewVideoHeight,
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

    if (state.devicePreviewMode == DevicePreviewMode.starting) {
      return const _DevicePreviewPlaceholder(
        icon: Icons.smartphone_outlined,
        title: 'Starting preview',
        subtitle: 'Opening low-latency video stream.',
        showSpinner: true,
      );
    }

    if (state.devicePreviewError != null) {
      return _DevicePreviewPlaceholder(
        icon: Icons.warning_amber_rounded,
        title: 'Preview unavailable',
        subtitle: state.devicePreviewError!,
        actionLabel: 'Retry',
        onAction: onRetry,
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
      subtitle: 'Select a connected device to start screen preview.',
    );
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
  });

  final String host;
  final int port;
  final String backendName;
  final int? videoWidth;
  final int? videoHeight;
  final ValueChanged<String> onPlaybackError;

  @override
  ConsumerState<_NativeDevicePreview> createState() =>
      _NativeDevicePreviewState();
}

class _NativeDevicePreviewState extends ConsumerState<_NativeDevicePreview> {
  final _controller = NativeMirrorController();
  final _adaptationPolicy = PreviewAdaptationPolicy();
  Timer? _statsTimer;
  var _startToken = 0;
  var _reportedError = false;

  @override
  void didUpdateWidget(covariant _NativeDevicePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.host == widget.host &&
        oldWidget.port == widget.port &&
        oldWidget.backendName == widget.backendName &&
        oldWidget.videoWidth == widget.videoWidth &&
        oldWidget.videoHeight == widget.videoHeight) {
      return;
    }
    _statsTimer?.cancel();
    _adaptationPolicy.reset();
    _reportedError = false;
    _startToken++;
  }

  @override
  void dispose() {
    _statsTimer?.cancel();
    super.dispose();
  }

  void _handlePlatformViewCreated(int viewId) {
    final token = ++_startToken;
    _reportedError = false;
    _adaptationPolicy.reset();
    _startStatsPolling(viewId, token);
  }

  void _startStatsPolling(int viewId, int token) {
    _statsTimer?.cancel();
    Future<void> poll() async {
      try {
        final stats = await _controller.getStats(viewId);
        if (!mounted || token != _startToken) return;
        if (!_reportedError &&
            stats.lastError != null &&
            stats.lastError!.isNotEmpty) {
          _reportedError = true;
          widget.onPlaybackError('Native preview failed: ${stats.lastError!}');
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
    return AppKitView(
      key: ValueKey(
        '${widget.host}:${widget.port}:${widget.backendName}:${widget.videoWidth}x${widget.videoHeight}',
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
}

class _StreamingDevicePreview extends StatefulWidget {
  const _StreamingDevicePreview({
    required this.url,
    required this.onPlaybackError,
  });

  final String url;
  final ValueChanged<String> onPlaybackError;

  @override
  State<_StreamingDevicePreview> createState() =>
      _StreamingDevicePreviewState();
}

class _StreamingDevicePreviewState extends State<_StreamingDevicePreview> {
  late final Player _player;
  late final VideoController _controller;
  StreamSubscription<String>? _errorSub;
  var _reportedError = false;
  var _openToken = 0;

  @override
  void initState() {
    super.initState();
    _player = Player(
      configuration: PlayerConfiguration(bufferSize: 8 * 1024, muted: true),
    );
    _controller = VideoController(_player);
    _errorSub = _player.stream.error.listen(_handlePlaybackError);
    _open();
  }

  @override
  void didUpdateWidget(covariant _StreamingDevicePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url == widget.url) return;
    _reportedError = false;
    _open();
  }

  @override
  void dispose() {
    unawaited(_errorSub?.cancel());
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

class _DevicePreviewPlaceholder extends StatelessWidget {
  const _DevicePreviewPlaceholder({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.showSpinner = false,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool showSpinner;
  final String? actionLabel;
  final VoidCallback? onAction;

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
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.replay, size: 16),
              label: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class _MessageStrip extends StatelessWidget {
  const _MessageStrip({required this.messages});

  final List<String> messages;

  @override
  Widget build(BuildContext context) {
    final visible = messages.reversed.take(2).toList();
    return Container(
      constraints: const BoxConstraints(minHeight: 44, maxHeight: 72),
      width: double.infinity,
      color: _UiColors.panel,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final message in visible)
            Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _UiColors.inkMuted,
                fontSize: 12,
                height: 1.25,
              ),
            ),
        ],
      ),
    );
  }
}

class _ToolbarIcon extends StatelessWidget {
  const _ToolbarIcon({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onPressed,
        color: _UiColors.ink,
        disabledColor: _UiColors.inkMuted.withValues(alpha: 0.45),
        icon: Icon(icon, size: 20),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill(this.label, {required this.available});

  final String label;
  final bool available;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 58),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: available
            ? _UiColors.accent.withValues(alpha: 0.14)
            : _UiColors.warning.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: available
              ? _UiColors.accent.withValues(alpha: 0.5)
              : _UiColors.warning.withValues(alpha: 0.5),
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: available ? _UiColors.accent : _UiColors.warning,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _InlineIssue extends StatelessWidget {
  const _InlineIssue({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _UiColors.warning.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _UiColors.warning.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Text(
          text,
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: _UiColors.warning,
            fontSize: 12,
            height: 1.3,
          ),
        ),
      ),
    );
  }
}

class _EmptyDevices extends StatelessWidget {
  const _EmptyDevices();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          'No Android devices',
          textAlign: TextAlign.center,
          style: TextStyle(color: _UiColors.inkMuted, fontSize: 14),
        ),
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
  static const bg = Color(0xFF101214);
  static const canvas = Color(0xFF0B0D0F);
  static const panel = Color(0xFF161A1D);
  static const surface = Color(0xFF1D2327);
  static const selected = Color(0xFF193035);
  static const line = Color(0xFF293137);
  static const lineStrong = Color(0xFF3A464D);
  static const phoneShell = Color(0xFF181B1E);
  static const ink = Color(0xFFE7ECEF);
  static const inkMuted = Color(0xFF9AA6AD);
  static const accent = Color(0xFF4EC6B8);
  static const warning = Color(0xFFE5A84C);
}
