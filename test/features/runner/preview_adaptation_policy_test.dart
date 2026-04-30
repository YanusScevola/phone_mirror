import 'package:phone_mirror/features/runner/domain/preview_adaptation_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PreviewAdaptationPolicy', () {
    test('ignores low-fps samples during startup warmup', () {
      final policy = PreviewAdaptationPolicy();
      final now = DateTime(2026, 1, 1, 12);

      expect(
        policy.observe(packetFps: 0, displayFps: 0, now: now),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 0,
          displayFps: 0,
          now: now.add(const Duration(seconds: 3)),
        ),
        PreviewAdaptationDecision.none,
      );
    });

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
          now: now.add(const Duration(seconds: 4)),
        ),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 5)),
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
          now: now.add(const Duration(seconds: 4)),
        ),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 8,
          displayFps: 20,
          now: now.add(const Duration(seconds: 5)),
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
          now: now.add(const Duration(seconds: 4)),
        ),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 5)),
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
          now: now.add(const Duration(seconds: 4)),
        ),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 5)),
        ),
        PreviewAdaptationDecision.lowerProfile,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 6)),
        ),
        PreviewAdaptationDecision.none,
      );

      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 7)),
        ),
        PreviewAdaptationDecision.none,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 8)),
        ),
        PreviewAdaptationDecision.none,
      );

      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 13)),
        ),
        PreviewAdaptationDecision.lowerProfile,
      );
      expect(
        policy.observe(
          packetFps: 60,
          displayFps: 30,
          now: now.add(const Duration(seconds: 14)),
        ),
        PreviewAdaptationDecision.none,
      );
    });
  });
}
