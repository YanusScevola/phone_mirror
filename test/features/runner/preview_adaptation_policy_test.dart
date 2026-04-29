import 'package:phone_mirror/features/runner/domain/preview_adaptation_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PreviewAdaptationPolicy', () {
    test('requests lower profile after two low-fps samples', () {
      final policy = PreviewAdaptationPolicy();
      final now = DateTime(2026, 1, 1, 12);

      expect(
        policy.observe(packetFps: 60, displayFps: 30, now: now),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 1)),
        ),
        PreviewAdaptationDecision.lowerProfile,
      );
    });

    test('requests lower profile when upstream packet fps is too low', () {
      final policy = PreviewAdaptationPolicy();
      final now = DateTime(2026, 1, 1, 12);

      expect(
        policy.observe(packetFps: 8, displayFps: 20, now: now),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 8,
          displayFps: 20,
          now: now.add(const Duration(seconds: 1)),
        ),
        PreviewAdaptationDecision.lowerProfile,
      );
    });

    test('resets streak after healthy fps sample', () {
      final policy = PreviewAdaptationPolicy();
      final now = DateTime(2026, 1, 1, 12);

      expect(
        policy.observe(packetFps: 60, displayFps: 30, now: now),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 55,
          now: now.add(const Duration(seconds: 1)),
        ),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 2)),
        ),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 3)),
        ),
        PreviewAdaptationDecision.lowerProfile,
      );
    });

    test('honors cooldown between profile downgrade requests', () {
      final policy = PreviewAdaptationPolicy();
      final now = DateTime(2026, 1, 1, 12);

      expect(
        policy.observe(packetFps: 60, displayFps: 30, now: now),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 1)),
        ),
        PreviewAdaptationDecision.lowerProfile,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 2)),
        ),
        PreviewAdaptationDecision.none,
      );

      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 3)),
        ),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 4)),
        ),
        PreviewAdaptationDecision.none,
      );

      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 11)),
        ),
        PreviewAdaptationDecision.lowerProfile,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 12)),
        ),
        PreviewAdaptationDecision.none,
      );
    });
  });
}
