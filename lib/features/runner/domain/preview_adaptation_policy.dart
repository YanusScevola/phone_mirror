enum PreviewAdaptationDecision { none, lowerProfile }

class PreviewAdaptationPolicy {
  PreviewAdaptationPolicy({
    this.minPacketFps = 45,
    this.minDisplayFps = 45,
    this.requiredLowFpsSamples = 2,
    this.cooldown = const Duration(seconds: 8),
  });

  final double minPacketFps;
  final double minDisplayFps;
  final int requiredLowFpsSamples;
  final Duration cooldown;

  int _lowFpsStreak = 0;
  DateTime? _lastProfileChangeAt;

  PreviewAdaptationDecision observe({
    required double packetFps,
    required double displayFps,
    required DateTime now,
  }) {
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
    _lastProfileChangeAt = null;
  }
}
