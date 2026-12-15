import 'package:flutter/material.dart';

/// គំរូសំឡេងតួអង្គខ្មែរ Offline ទាំង ៦ ប្រភេទ (Voice Profile)
///
/// ដំណើរការ៖
/// ១. បង្កើតសំឡេងខ្មែរគោលដោយប្រើ Native TTS (`km-KH`) លើទូរស័ព្ទ
/// ២. បម្លែងតាមរយៈ FFmpeg DSP (`aresample`, `asetrate`, `atempo`, `equalizer`)
///    ដើម្បីប្ដូរកម្រិតខ្ពស់ទាប (Pitch), ល្បឿន (Speed) និងសំនៀងតួអង្គ។
@immutable
class VoiceProfile {
  const VoiceProfile({
    required this.id,
    required this.englishName,
    required this.khmerName,
    required this.description,
    required this.pitchFactor,
    required this.speedFactor,
    required this.eqFilterChain,
    required this.badgeColor,
    required this.icon,
  });

  /// លេខសម្គាល់ផ្ទៃក្នុងរបស់ប្រភេទសំឡេង (ឧ. 'child_boy')
  final String id;

  /// ឈ្មោះជាភាសាអង់គ្លេស
  final String englishName;

  /// ឈ្មោះជាភាសាខ្មែរ (បង្ហាញលើកាត UI)
  final String khmerName;

  /// សង្ខេបលក្ខណៈសំឡេង (Pitch / Speed / EQ)
  final String description;

  /// មេគុណកម្រិតខ្ពស់ទាបសំឡេង (Pitch) ធៀបនឹង 44.1 kHz
  /// ឧទាហរណ៍៖ 1.30 = ខ្ពស់ជាងធម្មតា +30%, 0.80 = ទាបជាងធម្មតា -20%
  final double pitchFactor;

  /// មេគុណល្បឿននិយាយចុងក្រោយ (Speed)
  /// ឧទាហរណ៍៖ 1.05 = លឿន 1.05x, 0.88 = យឺត 0.88x
  final double speedFactor;

  /// ខ្សែ Filter កែពណ៌សំឡេង FFmpeg (Equalizer / Lowpass) ដើម្បីឱ្យសំឡេងច្បាស់ឬកក់ក្ដៅ
  final String eqFilterChain;

  /// ពណ៌ប្រចាំប្រភេទសំឡេងនីមួយៗក្នុង UI
  final Color badgeColor;

  /// រូបតំណាង Icon ប្រចាំតួអង្គ
  final IconData icon;

  /// កម្រិត Sample Rate ស្ដង់ដារ (44,100 Hz) សម្រាប់គណនា `asetrate` ឱ្យត្រឹមត្រូវ
  static const int baseSampleRate = 44100;

  /// បម្លែង Pitch Factor ទៅជាអក្សរភាគរយសម្រាប់បង្ហាញលើ UI (ឧ. "+30%", "-20%")
  String get pitchLabel {
    final int pct = ((pitchFactor - 1.0) * 100).round();
    return pct >= 0 ? '+$pct%' : '$pct%';
  }

  /// បម្លែង Speed Factor ទៅជាអក្សរសម្រាប់បង្ហាញលើ UI (ឧ. "1.05x")
  String get speedLabel => '${speedFactor.toStringAsFixed(2)}x';

  /// បង្កើតពាក្យបញ្ជា FFmpeg `-af` (Audio Filter) ពេញលេញសម្រាប់តួអង្គនេះ
  ///
  /// រូបមន្តគណនា៖
  /// 1. `aresample=44100` : តម្រឹម Sample Rate ពី Android/iOS TTS ឱ្យដូចគ្នាទាំងអស់ (44.1 kHz)
  /// 2. `asetrate=44100 * pitchFactor` : ដំឡើងឬបន្ទាប Pitch (ប៉ុន្តែវាក៏ធ្វើឱ្យល្បឿនផ្លាស់ប្ដូរដែរ)
  /// 3. `aresample=44100` : បម្លែង Sample Rate ត្រឡប់មក 44.1 kHz វិញ
  /// 4. `atempo=speedFactor / pitchFactor` : កែល្បឿនមករក `speedFactor` ពិតប្រាកដវិញ
  /// 5. `eqFilterChain` : កែប្រេកង់សំឡេង (Treble / Warmth)
  /// 6. `aformat=...stereo` : កំណត់ទម្រង់សំឡេងឱ្យស្ដង់ដារ ដើម្បីលាយជាមួយ `amix` ដោយមិន Error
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

  /// បញ្ជីសំឡេងតួអង្គខ្មែរទាំង ៦ ប្រភេទដែលមានស្រាប់ក្នុងកម្មវិធី
  static const List<VoiceProfile> presets = <VoiceProfile>[
    VoiceProfile(
      id: 'child_boy',
      englishName: 'Child Boy',
      khmerName: 'ក្មេងប្រុស',
      description: 'Pitch +30% • Speed 1.05x • Treble boost',
      pitchFactor: 1.30,
      speedFactor: 1.05,
      // បង្កើនប្រេកង់ខ្ពស់ (3200Hz) បន្តិច និងកាត់សំឡេងធ្ងន់ (180Hz) ឱ្យដូចសំឡេងក្មេងប្រុស
      eqFilterChain:
          'equalizer=f=3200:t=q:w=1.2:g=4,equalizer=f=180:t=q:w=1.0:g=-3',
      badgeColor: Color(0xFF38BDF8),
      icon: Icons.boy_rounded,
    ),
    VoiceProfile(
      id: 'child_girl',
      englishName: 'Child Girl',
      khmerName: 'ក្មេងស្រី',
      description: 'Pitch +35% • Speed 1.05x • Bright clarity',
      pitchFactor: 1.35,
      speedFactor: 1.05,
      // បង្កើនសំឡេងភ្លឺច្បាស់ (4200Hz) និងកាត់សំឡេងទាប (220Hz) ឱ្យស្រទន់ដូចក្មេងស្រី
      eqFilterChain:
          'equalizer=f=4200:t=q:w=1.3:g=5,equalizer=f=220:t=q:w=1.0:g=-4',
      badgeColor: Color(0xFFF472B6),
      icon: Icons.girl_rounded,
    ),
    VoiceProfile(
      id: 'teen_male',
      englishName: 'Teen / Young Male',
      khmerName: 'ជំទង់ប្រុស',
      description: 'Pitch +5% • Speed 1.00x • Balanced',
      pitchFactor: 1.05,
      speedFactor: 1.00,
      // តុល្យភាពសំឡេងយុវវ័យប្រុស (កក់ក្ដៅ 240Hz និងច្បាស់ 2600Hz)
      eqFilterChain:
          'equalizer=f=240:t=q:w=1.0:g=2,equalizer=f=2600:t=q:w=1.2:g=2',
      badgeColor: Color(0xFF8C52FF),
      icon: Icons.face_6_rounded,
    ),
    VoiceProfile(
      id: 'teen_female',
      englishName: 'Teen / Young Female',
      khmerName: 'ជំទង់ស្រី',
      description: 'Pitch +12% • Speed 1.00x • Crisp vocal',
      pitchFactor: 1.12,
      speedFactor: 1.00,
      // លើកសំឡេងច្បាស់ធម្មជាតិ (3000Hz) សម្រាប់យុវតី
      eqFilterChain: 'equalizer=f=3000:t=q:w=1.2:g=3',
      badgeColor: Color(0xFFC084FC),
      icon: Icons.face_3_rounded,
    ),
    VoiceProfile(
      id: 'elderly_male',
      englishName: 'Elderly Male',
      khmerName: 'មនុស្សចាស់ប្រុស',
      description: 'Pitch -20% • Speed 0.88x • Warm low-end',
      pitchFactor: 0.80,
      speedFactor: 0.88,
      // បង្កើនសំឡេងធ្ងន់ (180Hz) និងបន្ថយសំឡេងស្រួច (4500Hz) ឱ្យដូចសំឡេងតាៗ
      eqFilterChain:
          'equalizer=f=180:t=q:w=1.0:g=5,equalizer=f=4500:t=q:w=1.2:g=-3',
      badgeColor: Color(0xFFF59E0B),
      icon: Icons.elderly_rounded,
    ),
    VoiceProfile(
      id: 'elderly_female',
      englishName: 'Elderly Female',
      khmerName: 'មនុស្សចាស់ស្រី',
      description: 'Pitch -15% • Speed 0.90x • Soft warmth',
      pitchFactor: 0.85,
      speedFactor: 0.90,
      // សំឡេងកក់ក្ដៅទន់ភ្លន់ (240Hz) និងបន្ទន់ប្រេកង់លើស 6500Hz ឱ្យដូចសំឡេងយាយៗ
      eqFilterChain: 'equalizer=f=240:t=q:w=1.0:g=4,lowpass=f=6500',
      badgeColor: Color(0xFF00E676),
      icon: Icons.elderly_woman_rounded,
    ),
  ];
}
