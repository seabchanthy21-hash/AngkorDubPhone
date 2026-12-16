import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:angkor_dub_mobile/models/voice_profile.dart';
import 'package:angkor_dub_mobile/services/auto_voice_detector.dart';

Int16List _generateTonePcm({
  required double freqHz,
  double durationSec = 0.6,
  double amplitude = 0.5,
}) {
  final int count = (AutoVoiceDetector.sampleRate * durationSec).round();
  final Int16List out = Int16List(count);
  for (int i = 0; i < count; i++) {
    final double t = i / AutoVoiceDetector.sampleRate;
    final double val = amplitude * math.sin(2 * math.pi * freqHz * t);
    out[i] = (val * 32767).round().clamp(-32768, 32767);
  }
  return out;
}

void main() {
  test('VoiceProfile presets expose 6 distinct Khmer character profiles', () {
    expect(VoiceProfile.presets.length, 6);
    for (final VoiceProfile profile in VoiceProfile.presets) {
      expect(profile.buildFfmpegFilter(), contains('asetrate='));
      expect(profile.buildFfmpegFilter(), contains('atempo='));
    }
  });

  test('AutoVoiceDetector classifies elderly male, young female, and child voices', () {
    final AutoVoiceDetector detector = AutoVoiceDetector();
    final VoiceProfile fallback = VoiceProfile.presets[2];

    // Elderly male ~105 Hz
    final VoiceProfile elderlyMale = detector.detectFromPcmSamples(
      samples: _generateTonePcm(freqHz: 105.0),
      fallbackProfile: fallback,
    );
    expect(elderlyMale.id, 'elderly_male');

    // Teen/Young female ~215 Hz
    final VoiceProfile youngFemale = detector.detectFromPcmSamples(
      samples: _generateTonePcm(freqHz: 215.0),
      fallbackProfile: fallback,
    );
    expect(youngFemale.id, 'teen_female');

    // Child girl ~330 Hz
    final VoiceProfile childGirl = detector.detectFromPcmSamples(
      samples: _generateTonePcm(freqHz: 330.0),
      fallbackProfile: fallback,
    );
    expect(childGirl.id, 'child_girl');

    // Child boy ~270 Hz
    final VoiceProfile childBoy = detector.detectFromPcmSamples(
      samples: _generateTonePcm(freqHz: 270.0),
      fallbackProfile: fallback,
    );
    expect(childBoy.id, 'child_boy');
  });
}
