enum PreviewAdaptationDecision { none, lowerProfile }

class PreviewAdaptationPolicy {
  PreviewAdaptationPolicy({
    this.minPacketFps = 45,
    this.minDisplayFps = 45,
    this.requiredLowFpsSamples = 2,
    this.cooldown = const Duration(seconds: 8),
    this.warmup = const Duration(seconds: 4),
  });

  final double minPacketFps;
  final double minDisplayFps;
  final int requiredLowFpsSamples;
  final Duration cooldown;
  final Duration warmup;

  int _lowFpsStreak = 0;
  DateTime? _firstObservedAt;
  DateTime? _lastProfileChangeAt;

  PreviewAdaptationDecision observe({
    required double packetFps,
    required double displayFps,
    required DateTime now,
  }) {
    final firstObservedAt = _firstObservedAt ?? now;
    _firstObservedAt = firstObservedAt;
    if (now.difference(firstObservedAt) < warmup) {
      _lowFpsStreak = 0;
      return PreviewAdaptationDecision.none;
    }

    final isLowFps = packetFps < minPacketFps || displayFps < minDisplayFps;
    if (isLowFps) {
      _lowFpsStreak += 1;
    } else {
      _lowFpsStreak = 0;
    }

    if (_lowFpsStreak < requiredLowFpsSamples) {
      return PreviewAdaptationDecision.none;
    }

    final lastProfileChangeAt = _lastProfileChangeAt;
    if (lastProfileChangeAt != null &&
        now.difference(lastProfileChangeAt) < cooldown) {
      return PreviewAdaptationDecision.none;
    }

    _lowFpsStreak = 0;
    _lastProfileChangeAt = now;
    return PreviewAdaptationDecision.lowerProfile;
  }

  void reset() {
    _lowFpsStreak = 0;
    _firstObservedAt = null;
    _lastProfileChangeAt = null;
  }
}
