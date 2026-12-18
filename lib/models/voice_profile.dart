import 'package:flutter/material.dart';

/// គំរូសំឡេងតួអង្គខ្មែរទាំង ២ ប្រភេទ (តួអង្គប្រុស ១ + តួអង្គស្រី ១)
///
/// - **Online (4G/Wi-Fi, គ្មាន API Key)៖**
///   - **តួអង្គប្រុស (`male`):** Microsoft **ពិសិដ្ឋ (`km-KH-PisethNeural`)**
///   - **តួអង្គស្រី (`female`):** Microsoft **ស្រីម៉ុម (`km-KH-SreymomNeural`)**
/// - **Offline Fallback (ពេលដាច់អ៊ីនធឺណិត)៖**
///   - រក្សាតែសំឡេងប្រុស **`mms-tts #06`** (`Pitch +6%`, `Speed 1.02x`, `240Hz +2dB, 2800Hz +3dB`) តែមួយគត់!
@immutable
class VoiceProfile {
  const VoiceProfile({
    required this.id,
    required this.englishName,
    required this.khmerName,
    required this.description,
    required this.edgeVoiceName,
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

  /// សង្ខេបលក្ខណៈសំឡេង
  final String description;

  /// ឈ្មោះសំឡេង Microsoft Edge-TTS (`km-KH-PisethNeural` / `km-KH-SreymomNeural`)
  final String edgeVoiceName;

  /// មេគុណ Pitch (ប្រើសម្រាប់ Offline Fallback `mms-tts #06`)
  final double pitchFactor;

  /// មេគុណ Speed (ប្រើសម្រាប់ Offline Fallback `mms-tts #06`)
  final double speedFactor;

  /// ខ្សែ Filter FFmpeg EQ (ប្រើសម្រាប់ Offline Fallback `mms-tts #06`)
  final String eqFilterChain;

  /// ពណ៌ប្រចាំតួអង្គក្នុង UI
  final Color badgeColor;

  /// រូបតំណាង Icon ប្រចាំតួអង្គ
  final IconData icon;

  /// កម្រិត Sample Rate ស្ដង់ដារ (44,100 Hz)
  static const int baseSampleRate = 44100;

  bool get isFemale => id == 'female';
  bool get isMale => id == 'male';

  /// ស្លាកល្បឿន/ស្ទាយ៍សង្ខេបសម្រាប់បង្ហាញលើកាត UI
  String get pitchLabel => isFemale ? 'Sreymom' : 'Piseth';
  String get speedLabel => 'Edge AI';

  /// បង្កើតពាក្យបញ្ជា FFmpeg `-af` សម្រាប់ Offline Fallback `mms-tts #06` (`+6%`, `1.02x`, `240Hz/2800Hz`)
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

  /// សំឡេងតួអង្គប្រុស៖ Online = ពិសិដ្ឋ • Offline Fallback = MMS-TTS #06 (`+6%`, `1.02x`)
  static const VoiceProfile male = VoiceProfile(
    id: 'male',
    englishName: 'Piseth (Male)',
    khmerName: 'ពិសិដ្ឋ (ប្រុស)',
    description: 'Online: Piseth • Offline: MMS-TTS #06 (+6%, 1.02x)',
    edgeVoiceName: 'km-KH-PisethNeural',
    pitchFactor: 1.06,
    speedFactor: 1.02,
    eqFilterChain:
        'equalizer=f=240:t=q:w=1.0:g=2,equalizer=f=2800:t=q:w=1.2:g=3',
    badgeColor: Color(0xFF8C52FF),
    icon: Icons.face_6_rounded,
  );

  /// សំឡេងតួអង្គស្រី៖ Online = ស្រីម៉ុម • Offline Fallback = MMS-TTS #06
  static const VoiceProfile female = VoiceProfile(
    id: 'female',
    englishName: 'Sreymom (Female)',
    khmerName: 'ស្រីម៉ុម (ស្រី)',
    description: 'Online: Sreymom • Offline: MMS-TTS #06 fallback',
    edgeVoiceName: 'km-KH-SreymomNeural',
    pitchFactor: 1.06,
    speedFactor: 1.02,
    eqFilterChain:
        'equalizer=f=240:t=q:w=1.0:g=2,equalizer=f=2800:t=q:w=1.2:g=3',
    badgeColor: Color(0xFF00E676),
    icon: Icons.face_3_rounded,
  );

  /// បញ្ជីសំឡេងតួអង្គទាំង ២ (ប្រុស ១ + ស្រី ១)
  static const List<VoiceProfile> presets = <VoiceProfile>[
    male,
    female,
  ];
}
