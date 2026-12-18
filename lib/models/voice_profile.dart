import 'package:flutter/material.dart';

/// គំរូសំឡេងតួអង្គខ្មែរទាំង ២ ប្រភេទ (តួអង្គប្រុស ១ + តួអង្គស្រី ១)
///
/// ប្រើ Microsoft Edge Neural TTS តាម 4G/Wi-Fi (ឥតប្រើ API Key)៖
/// - **តួអង្គប្រុស (`male`):** Microsoft **ពិសិដ្ឋ (`km-KH-PisethNeural`)**
/// - **តួអង្គស្រី (`female`):** Microsoft **ស្រីម៉ុម (`km-KH-SreymomNeural`)**
@immutable
class VoiceProfile {
  const VoiceProfile({
    required this.id,
    required this.englishName,
    required this.khmerName,
    required this.description,
    required this.edgeVoiceName,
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

  /// ពណ៌ប្រចាំតួអង្គក្នុង UI
  final Color badgeColor;

  /// រូបតំណាង Icon ប្រចាំតួអង្គ
  final IconData icon;

  bool get isFemale => id == 'female';
  bool get isMale => id == 'male';

  /// ស្លាកសង្ខេបសម្រាប់បង្ហាញលើកាត UI
  String get pitchLabel => isFemale ? 'Sreymom' : 'Piseth';
  String get speedLabel => 'Online';

  /// សំឡេងតួអង្គប្រុស៖ Microsoft Edge-TTS ពិសិដ្ឋ (`km-KH-PisethNeural`)
  static const VoiceProfile male = VoiceProfile(
    id: 'male',
    englishName: 'Piseth (Male)',
    khmerName: 'ពិសិដ្ឋ (ប្រុស)',
    description: 'Microsoft Neural ពិសិដ្ឋ (4G/Wi-Fi)',
    edgeVoiceName: 'km-KH-PisethNeural',
    badgeColor: Color(0xFF8C52FF),
    icon: Icons.face_6_rounded,
  );

  /// សំឡេងតួអង្គស្រី៖ Microsoft Edge-TTS ស្រីម៉ុម (`km-KH-SreymomNeural`)
  static const VoiceProfile female = VoiceProfile(
    id: 'female',
    englishName: 'Sreymom (Female)',
    khmerName: 'ស្រីម៉ុម (ស្រី)',
    description: 'Microsoft Neural ស្រីម៉ុម (4G/Wi-Fi)',
    edgeVoiceName: 'km-KH-SreymomNeural',
    badgeColor: Color(0xFF00E676),
    icon: Icons.face_3_rounded,
  );

  /// បញ្ជីសំឡេងតួអង្គទាំង ២ (ប្រុស ១ + ស្រី ១)
  static const List<VoiceProfile> presets = <VoiceProfile>[
    male,
    female,
  ];
}
