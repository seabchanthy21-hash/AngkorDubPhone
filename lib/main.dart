import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';

/// ចំណុចចាប់ផ្ដើមដំបូងបំផុតរបស់កម្មវិធី AngkorDub Mobile
void main() {
  // ធានាថា Flutter Engine និង Platform Channels ត្រូវបានចាប់ផ្ដើមរួចរាល់មុនបើក UI
  WidgetsFlutterBinding.ensureInitialized();

  // កំណត់ពណ៌ Status Bar ខាងលើ និង Navigation Bar ខាងក្រោមឱ្យស៊ីជាមួយ Dark Mode (#15161F)
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFF15161F),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  runApp(const AngkorDubApp());
}

/// Widget ឫសគល់ (Root Widget) ដែលកំណត់ Theme ពណ៌ងងឹតសម្រាប់កម្មវិធីទាំងមូល
class AngkorDubApp extends StatelessWidget {
  const AngkorDubApp({super.key});

  // ក្ដារពណ៌ស្នូលរបស់ AngkorDub Mobile
  static const Color bgDark = Color(0xFF15161F);      // ផ្ទៃខាងក្រោយងងឹត
  static const Color cardDark = Color(0xFF1D1F2E);    // ផ្ទៃកាត (Card)
  static const Color purpleAccent = Color(0xFF8C52FF); // ពណ៌ស្វាយស្នូល
  static const Color greenAccent = Color(0xFF00E676);  // ពណ៌បៃតងភ្លឺ

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AngkorDub Mobile',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bgDark,
        colorScheme: const ColorScheme.dark(
          surface: cardDark,
          primary: purpleAccent,
          secondary: greenAccent,
          onPrimary: Colors.white,
          onSecondary: Colors.black,
        ),
        // រចនាបថ Card រួម (ជ្រុងមូល 18px និងស៊ុមស្ដើងពណ៌ #2B2E43)
        cardTheme: CardThemeData(
          color: cardDark,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFF2B2E43)),
          ),
        ),
      ),
      // បើកអេក្រង់មេ HomeScreen
      home: const HomeScreen(),
    );
  }
}
