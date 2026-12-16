import 'package:flutter_test/flutter_test.dart';

import 'package:angkor_dub_mobile/models/voice_profile.dart';

void main() {
  test('VoiceProfile presets expose 6 distinct Khmer character profiles', () {
    expect(VoiceProfile.presets.length, 6);
    for (final VoiceProfile profile in VoiceProfile.presets) {
      expect(profile.buildFfmpegFilter(), contains('asetrate='));
      expect(profile.buildFfmpegFilter(), contains('atempo='));
    }
  });
}
