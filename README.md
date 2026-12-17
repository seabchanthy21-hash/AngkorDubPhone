# AngkorDub Mobile (កម្មវិធីបញ្ចូលសំឡេងវីដេអូខ្មែរ ១០០% មិនប្រើអ៊ីនធឺណិត)

**AngkorDub Mobile** គឺជាកម្មវិធីទូរស័ព្ទ (iPhone 12 Pro / iOS និង Android) សម្រាប់បកប្រែ និងបញ្ចូលសំឡេងវីដេអូពី **ភាសាចិន ➔ ភាសាខ្មែរ** ដោយដំណើរការ **១០០% Offline នៅលើម៉ាស៊ីនផ្ទាល់** មិនប្រើ Cloud API ឬ API Key អ្វីទាំងអស់។

បច្ចេកវិទ្យាស្នូល៖
- **Flutter / Dart** (ចំណុចប្រទាក់ Dark Mode ទំនើប)
- **FFmpeg (`ffmpeg_kit_flutter_new`)** (កាត់វីដេអូ 2 នាទី, បំបែកសំឡេង, កាត់សំឡេងនិយាយចិន, បម្លែងសំឡេង 6 ប្រភេទ, តម្រឹមម៉ោង និងបញ្ចូលវីដេអូ)
- **Whisper.cpp (`whisper_flutter_new`)** (ស្ដាប់សំឡេងភាសាចិនចេញជាអត្ថបទ និងពេលវេលា Timestamp)
- **NLLB-200 Direct Translation (`flutter_onnxruntime` + `boat1603/nllb-200-distilled-600M-mobile`)** (បកប្រែផ្ទាល់ **ចិន ➔ ខ្មែរ** តែមួយតង់ ១០០% Offline បន្ទាប់ពីទាញយក Model លើកដំបូងតាម 4G/5G ឬ Wi-Fi)
- **Sherpa-ONNX Neural Khmer TTS (`sherpa_onnx` + Meta MMS Khmer VITS)** (អានអត្ថបទខ្មែរចេញជាសំឡេង ១០០% Offline លើ **iPhone 12 Pro** ព្រោះ iOS មិនមានសំឡេងខ្មែរក្នុងប្រព័ន្ធទេ; និងមាន `flutter_tts` ជាជម្រើសបម្រុងលើ Android)

---

## រចនាសម្ព័ន្ធគម្រោង (Project Structure)

```text
ToolDubPhoneIOS/
├── pubspec.yaml                                  # បញ្ជី Library/Package ទាំងអស់របស់ Flutter
├── .github/workflows/build_ios_ipa.yml           # GitHub Actions Build iOS IPA ស្វ័យប្រវត្តិពី Windows
├── scripts/export_khmer_tts_onnx.py              # Script បម្លែង Khmer MMS-TTS ទៅជា Sherpa-ONNX
├── assets/khmer_tts/                             # ទីតាំងផ្ទុក model.onnx និង tokens.txt (បង្កើតពេល CI Build)
├── lib/
│   ├── main.dart                                 # ចំណុចចាប់ផ្ដើមកម្មវិធី និងកំណត់ Theme ពណ៌ងងឹត
│   ├── models/
│   │   ├── dubbing_models.dart                   # គំរូទិន្នន័យ (Subtitle, Progress, Result, Stage)
│   │   └── voice_profile.dart                    # គំរូសំឡេងតួអង្គ ៦ ប្រភេទ និងរូបមន្ត FFmpeg DSP
│   ├── services/
│   │   ├── auto_voice_detector.dart              # វិភាគប្រេកង់សំឡេងដើមចាប់តួអង្គ ក្មេង/ជំទង់/ចាស់ ស្វ័យប្រវត្តិ
│   │   ├── nllb_khmer_translator.dart            # ម៉ាស៊ីនបកប្រែផ្ទាល់ ចិន ➔ ខ្មែរ (NLLB-200 ONNX + ទាញយកតាម 4G/Wi-Fi)
│   │   └── offline_pipeline_service.dart         # ម៉ាស៊ីនស្នូល ៥ ដំណាក់កាល (កាត់ Chunk -> Whisper -> NLLB-200 -> Sherpa TTS -> Sync -> Merge)
│   └── screens/
│       └── home_screen.dart                      # អេក្រង់មេ (រើសវីដេអូពី Photos/Files, សំឡេង, Progress, Video Preview, Save Gallery)
├── android/
│   └── app/
│       ├── build.gradle                          # ការកំណត់ Android SDK (minSdk 24, arm64-v8a)
│       └── src/main/AndroidManifest.xml          # សិទ្ធិអាន/រក្សាទុកវីដេអូ និងរកម៉ាស៊ីន TTS លើ Android
└── ios/
    ├── Podfile                                   # ការកំណត់ iOS 14.0+ សម្រាប់ C++ AI Frameworks
    └── Runner/Info.plist                         # សិទ្ធិ Photo Library លើ iPhone/iPad
```

---

## ដំណើរការ ៥ ដំណាក់កាល (5-Stage Offline Pipeline)

កម្មវិធីត្រូវបានរចនាឡើងដើម្បី **ការពារកុំឱ្យគាំង RAM (OOM) និងកុំឱ្យទូរស័ព្ទក្ដៅខ្លាំង** លើ iPhone 12 Pro (RAM 6GB) និង Android (RAM 8GB+) សម្រាប់វីដេអូវែងដល់ **១០+ នាទី**៖

1. **ដំណាក់កាលទី ១ — កាត់វីដេអូជាកំណាត់ ២ នាទី និងដកសំឡេង (`ffmpeg_kit_flutter_new`)**
   - កាត់វីដេអូដើមជាកំណាត់ **120 វិនាទី (2 នាទី)** ដោយប្រើ `-c copy -reset_timestamps 1` ដើម្បីល្បឿនលឿនបំផុត (មិន Encode វីដេអូឡើងវិញទេ)។
   - បម្លែងសំឡេងក្នុងកំណាត់នីមួយៗទៅជា **16kHz Mono WAV** (`-ar 16000 -ac 1 -c:a pcm_s16le`) សម្រាប់ Whisper។
   - ប្រសិនបើបើកមុខងារ **"Remove Original Chinese Vocals"** វានឹងប្រើ Filter `stereotools=mlev=0.08` និង EQ កាត់ប្រេកង់សំឡេងមនុស្សចេញ ដោយរក្សាភ្លេង Background (BGM) ទុកដដែល។

2. **ដំណាក់កាលទី ២ — បំប្លែងសំឡេងចិនទៅជាអត្ថបទ (`whisper_flutter_new`)**
   - ប្រើ Model ទំហំស្រាល `ggml-base.bin` (`WhisperModel.base`) កំណត់ `language: 'zh'` ដើម្បីចាប់យកអក្សរចិន និងម៉ោង `fromTs` ➔ `toTs` យ៉ាងជាក់លាក់។
   - បន្ទាប់ពីស្ដាប់រួច ឯកសារ WAV ត្រូវបានលុបភ្លាមៗដើម្បីសន្សំ RAM និងទំហំផ្ទុក។

3. **ដំណាក់កាលទី ៣ — បកប្រែផ្ទាល់ ភាសាចិន ➔ ខ្មែរ Offline (`NLLB-200 ONNX`)**
   - ពេលបើកកម្មវិធីលើកដំបូង កម្មវិធីទាញយក Model បកប្រែផ្ទាល់ **`nllb-200-distilled-600M-mobile`** (~628 MB) ដោយប្រើ Dart HTTP ដែលដំណើរការទាំង **អ៊ីនធឺណិតទូរស័ព្ទ (4G/5G)** និង **Wi-Fi**។
   - បន្ទាប់មកដំណើរការបកប្រែផ្ទាល់ **ចិន (`zho_Hans`) ➔ ខ្មែរ (`khm_Khmr`)** ដោយមិនឆ្លងកាត់ភាសាអង់គ្លេសឡើយ ព្រមទាំងសម្រួលឃ្លាខ្មែរ (`។ `) ឱ្យ TTS អានបានធម្មជាតិ។

4. **ដំណាក់កាលទី ៤ — អានជាសំឡេងខ្មែរ Offline និងបម្លែងសំឡេង ៦ តួអង្គ (`sherpa_onnx` / `flutter_tts` + `FFmpeg DSP`)**
   - ប្រើ **Sherpa-ONNX** (`model.onnx` + `tokens.txt` ពី `facebook/mms-tts` `khm`) ជាម៉ាស៊ីនសំឡេងខ្មែរ Offline ស្នូលលើ **iPhone 12 Pro** (និងបម្រុង `flutter_tts` `km-KH` លើ Android)។
   - បន្ទាប់មកឆ្លងកាត់ FFmpeg Audio DSP (`aresample`, `asetrate`, `atempo`, `equalizer`, `lowpass`) ដើម្បីបង្កើតជាសំឡេង **៦ ប្រភេទ**：
     1. **ក្មេងប្រុស (Child Boy):** សំឡេងខ្ពស់ `+30%`, ល្បឿន `1.05x`, បង្កើនសំឡេងស្រួច (Treble)
     2. **ក្មេងស្រី (Child Girl):** សំឡេងខ្ពស់ `+35%`, ល្បឿន `1.05x`, សំឡេងភ្លឺច្បាស់
     3. **ជំទង់ប្រុស (Teen/Young Male):** សំឡេង `+5%`, ល្បឿន `1.00x`, តុល្យភាពធម្មជាតិ
     4. **ជំទង់ស្រី (Teen/Young Female):** សំឡេង `+12%`, ល្បឿន `1.00x`, ច្បាស់រលូន
     5. **មនុស្សចាស់ប្រុស (Elderly Male):** សំឡេងទាប `-20%`, ល្បឿន `0.88x`, ធ្ងន់កក់ក្ដៅ
     6. **មនុស្សចាស់ស្រី (Elderly Female):** សំឡេងទាប `-15%`, ល្បឿន `0.90x`, ទន់ភ្លន់

5. **ដំណាក់កាលទី ៥ — តម្រឹមម៉ោងឆ្លាតវៃ និងផ្គុំវីដេអូចុងក្រោយ (`Smart Timing Sync & Merge`)**
   - ប្រៀបធៀបប្រវែងសំឡេងខ្មែរដែលអានបាន ជាមួយប្រវែងប្រឡោះពេលចិន (`end - start`)៖ បើវែងជាង កម្មវិធីនឹងបង្កើនល្បឿន `atempo` ដោយស្វ័យប្រវត្តិ (កំណត់អតិបរមា **`1.35x`** ដើម្បីឱ្យស្ដាប់ច្បាស់) និងកាត់ជាន់គ្នាដើម្បីកុំឱ្យសំឡេងជាន់លើប្រយោគបន្ទាប់។
   - ដាក់សំឡេងនីមួយៗចំម៉ោងដោយ `adelay` និងលាយបញ្ចូលគ្នាដោយ `amix=normalize=0` រួចផ្គុំចូលកំណាត់វីដេអូ ២ នាទី ហើយលុប Cache ចោលភ្លាមៗមុនបន្តទៅ Chunk បន្ទាប់។
   - ចុងក្រោយ តភ្ជាប់កំណាត់វីដេអូទាំងអស់ទៅជា `final_khmer_dubbed_<id>.mp4`។

---

## របៀប Build និងដំឡេងចូល iPhone 12 Pro ពី Windows (ដោយគ្មាន Mac)

1. **បង្ហោះកូដទៅ GitHub៖**
   - បង្កើត Repository លើ GitHub ហើយ Push Folder `ToolDubPhoneIOS` ទាំងមូលទៅ Branch `main`។
2. **Build `.ipa` ស្វ័យប្រវត្តិលើ Cloud macOS (GitHub Actions)៖**
   - ចូល Tab **Actions** ក្នុង GitHub ➔ Workflow **`Build AngkorDub iOS IPA (Unsigned for Sideloadly)`** នឹងរត់ដោយស្វ័យប្រវត្តិ (ឬចុច **Run workflow**)។
   - វានឹងបម្លែង Model Khmer ONNX (`model.onnx` + `tokens.txt`), បញ្ចូលទៅក្នុង App, Compile លើ Xcode (`macos-latest`), ហើយចងចេញជា Artifact **`AngkorDub-iPhone12Pro-IPA`** (`AngkorDub-unsigned.ipa`)។
   - Download File `.ipa` នោះមកទុកលើ Windows។
3. **ដំឡេងចូល iPhone 12 Pro តាម Sideloadly (លើ Windows)៖**
   - ដំឡើង **iTunes (កំណែទាញពីគេហទំព័រ Apple មិនមែន Microsoft Store)** និង **Sideloadly** លើ Windows។
   - ដោតខ្សែ USB ភ្ជាប់ iPhone 12 Pro ➔ ចុច **Trust This Computer**។
   - បើក Sideloadly ➔ ទាញ File `AngkorDub-unsigned.ipa` ចូល ➔ វាយ Apple ID ➔ ចុច **Start**។
   - លើ iPhone 12 Pro៖
     - បើក **Settings → Privacy & Security → Developer Mode → On** (Restart iPhone បើទើបបើកដំបូង)។
     - ចូល **Settings → General → VPN & Device Management** ➔ ចុច **Trust** Apple ID របស់អ្នក។
4. **ការបើកប្រើលើកដំបូង (First Launch)៖**
   - បើកកម្មវិធីលើកដំបូងពេលមាន **4G/5G ឬ Wi-Fi** ដើម្បីទាញយក Model បកប្រែផ្ទាល់ NLLB-200 (~628 MB) និង Whisper `ggml-base.bin` (~142 MB) មកទុកក្នុងទូរស័ព្ទម្ដងគត់។ ចំណែកសំឡេងខ្មែរ **Sherpa-ONNX** ត្រូវបានខ្ចប់ក្នុង `.ipa` រួចស្រេច! បន្ទាប់មកអាចជ្រើសរើសវីដេអូពី **Photos** ឬ **Files** ហើយដំណើរការ **១០០% Offline**។
