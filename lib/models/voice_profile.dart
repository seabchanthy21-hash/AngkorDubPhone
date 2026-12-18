import 'package:flutter/material.dart';

/// ប្រភេទម៉ាស៊ីនសំឡេងខ្មែរ Offline ដែលគាំទ្រដោយតួអង្គនីមួយៗ
enum VoiceEngineType {
  /// សំឡេងប្រុស៖ `facebook/mms-tts-khm` (Sherpa-ONNX ឬ System TTS Android)
  sherpaMmsMale,

  /// សំឡេងស្រី៖ `sengtha/khmer-tts-female-v2` (`khmer_tts_ls100.onnx`)
  khmerV2Female,
}

/// គំរូសំឡេងតួអង្គខ្មែរ Offline ទាំង ២ ប្រភេទ (តួអង្គប្រុស ១ + តួអង្គស្រី ១)
///
/// គូ C ដែលបានជ្រើសរើស៖
/// ១. **តួអង្គប្រុស (`male`)៖** ប្រើ `mms-tts` ជាមួយ Pitch `+6%`, Speed `1.02x`, EQ `240Hz +2dB, 2800Hz +3dB`
/// ២. **តួអង្គស្រី (`female`)៖** ប្រើ `khmer_tts_ls100.onnx` ជាមួយ Pitch `+8%`, Speed `1.05x`, EQ `3400Hz +3.5dB`
@immutable
class VoiceProfile {
  const VoiceProfile({
    required this.id,
    required this.englishName,
    required this.khmerName,
    required this.description,
    required this.engineType,
    required this.pitchFactor,
    required this.speedFactor,
    required this.eqFilterChain,
    required this.badgeColor,
    required this.icon,
  });

  /// លេខសម្គាល់ផ្ទៃក្នុង ('male' ឬ 'female')
  final String id;

  /// ឈ្មោះជាភាសាអង់គ្លេស
  final String englishName;

  /// ឈ្មោះជាភាសាខ្មែរ (បង្ហាញលើកាត UI និង Live Subtitle)
  final String khmerName;

  /// សង្ខេបលក្ខណៈសំឡេង (Engine / Pitch / Speed)
  final String description;

  /// ម៉ាស៊ីន TTS ដែលតួអង្គនេះប្រើ
  final VoiceEngineType engineType;

  /// មេគុណកម្រិតខ្ពស់ទាបសំឡេង (Pitch) ធៀបនឹង 44.1 kHz
  final double pitchFactor;

  /// មេគុណល្បឿននិយាយចុងក្រោយ (Speed)
  final double speedFactor;

  /// ខ្សែ Filter កែពណ៌សំឡេង FFmpeg (Highpass / Equalizer)
  final String eqFilterChain;

  /// ពណ៌ប្រចាំតួអង្គក្នុង UI
  final Color badgeColor;

  /// រូបតំណាង Icon ប្រចាំតួអង្គ
  final IconData icon;

  /// កម្រិត Sample Rate ស្ដង់ដារ (44,100 Hz)
  static const int baseSampleRate = 44100;

  bool get isFemale => id == 'female';
  bool get isMale => id == 'male';

  /// បម្លែង Pitch Factor ទៅជាអក្សរភាគរយសម្រាប់បង្ហាញលើ UI (ឧ. "+6%", "+8%")
  String get pitchLabel {
    final int pct = ((pitchFactor - 1.0) * 100).round();
    return pct >= 0 ? '+$pct%' : '$pct%';
  }

  /// បម្លែង Speed Factor ទៅជាអក្សរសម្រាប់បង្ហាញលើ UI (ឧ. "1.02x")
  String get speedLabel => '${speedFactor.toStringAsFixed(2)}x';

  /// បង្កើតពាក្យបញ្ជា FFmpeg `-af` (Audio Filter) ពេញលេញសម្រាប់តួអង្គនេះ
  String buildFfmpegFilter() {
    final int shiftedRate = (baseSampleRate * pitchFactor).round();
    final double compensatingTempo = (speedFactor / pitchFactor).clamp(0.5, 2.0);
    final String eqPart = eqFilterChain.isNotEmpty ? ',$eqFilterChain' : '';

    return 'aresample=$baseSampleRate,'
        'asetrate=$shiftedRate,'
        'aresample=$baseSampleRate,'
        'atempo=${compensatingTempo.toStringAsFixed(4)}'
        '$eqPart,'
        'aformat=sample_fmts=fltp:sample_rates=$baseSampleRate:channel_layouts=stereo';
  }

  /// គំរូសំឡេងតួអង្គប្រុស (`mms-tts` #06)
  static const VoiceProfile male = VoiceProfile(
    id: 'male',
    englishName: 'Male Voice',
    khmerName: 'តួអង្គប្រុស',
    description: 'MMS-TTS • Pitch +6% • Speed 1.02x • Smooth & clear',
    engineType: VoiceEngineType.sherpaMmsMale,
    pitchFactor: 1.06,
    speedFactor: 1.02,
    eqFilterChain:
        'equalizer=f=240:t=q:w=1.0:g=2,equalizer=f=2800:t=q:w=1.2:g=3',
    badgeColor: Color(0xFF8C52FF),
    icon: Icons.face_6_rounded,
  );

  /// គំរូសំឡេងតួអង្គស្រី (`sengtha/khmer-tts-female-v2` `khmer_tts_ls100.onnx` #10)
  static const VoiceProfile female = VoiceProfile(
    id: 'female',
    englishName: 'Female Voice',
    khmerName: 'តួអង្គស្រី',
    description: 'Khmer TTS v2 • Pitch +8% • Speed 1.05x • Modern & bright',
    engineType: VoiceEngineType.khmerV2Female,
    pitchFactor: 1.08,
    speedFactor: 1.05,
    eqFilterChain:
        'highpass=f=130,equalizer=f=220:t=q:w=1.0:g=-2,equalizer=f=3400:t=q:w=1.3:g=3.5',
    badgeColor: Color(0xFF00E676),
    icon: Icons.face_3_rounded,
  );

  /// បញ្ជីសំឡេងតួអង្គទាំង ២ (ប្រុស ១ + ស្រី ១)
  static const List<VoiceProfile> presets = <VoiceProfile>[
    male,
    female,
  ];
}
