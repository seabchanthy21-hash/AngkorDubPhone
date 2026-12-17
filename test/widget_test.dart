import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:angkor_dub_mobile/models/voice_profile.dart';
import 'package:angkor_dub_mobile/services/auto_voice_detector.dart';
import 'package:angkor_dub_mobile/services/nllb_khmer_translator.dart';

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

  test('NllbBpeTokenizer encodes Chinese and decodes Khmer tokens cleanly', () {
    final Map<String, dynamic> mockTokenizerJson = <String, dynamic>{
      'model': <String, dynamic>{
        'vocab': <String, dynamic>{
          '<s>': 0,
          '<pad>': 1,
          '</s>': 2,
          '<unk>': 3,
          '▁你': 10,
          '好': 11,
          '▁សួ': 20,
          'ស្ដី': 21,
          'khm_Khmr': 256092,
          'zho_Hans': 256200,
        },
        'merges': <String>[
          '▁ 你',
          '▁ សួ',
        ],
      },
    };

    final NllbBpeTokenizer tokenizer =
        NllbBpeTokenizer.fromJsonMap(mockTokenizerJson);

    final List<int> encoded = tokenizer.encodeChinese('你好');
    expect(encoded, <int>[256200, 10, 11, 2]);

    final String decoded =
        tokenizer.decodeKhmer(<int>[2, 256092, 20, 21, 2]);
    expect(decoded, 'សួស្ដី');
  });
}
