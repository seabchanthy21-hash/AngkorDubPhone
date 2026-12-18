import 'package:flutter/foundation.dart';

/// ដំណាក់កាលលម្អិតទាំងអស់នៅក្នុងម៉ាស៊ីនបញ្ចូលសំឡេង ៥ ជំហាន (Pipeline Stage)
enum PipelineStage {
  idle,                  // រួចរាល់ រង់ចាំការបញ្ជា
  preparingModels,       // កំពុងពិនិត្យ/ទាញយក Model Offline (ML Kit + TTS)
  splittingVideo,        // ដំណាក់កាល ១៖ កាត់វីដេអូជាកំណាត់ ២ នាទី
  extractingAudio,       // ដំណាក់កាល ១៖ ដកសំឡេង 16kHz WAV និងកាត់សំឡេងចិន (បើបើក)
  transcribingWhisper,   // ដំណាក់កាល ២៖ ស្ដាប់សំឡេងចិនដោយ Whisper.cpp
  translatingMlKit,      // ដំណាក់កាល ៣៖ បកប្រែ ចិន ➔ ខ្មែរ ដោយ Google ML Kit
  synthesizingTtsAndDsp, // ដំណាក់កាល ៤៖ អានជាខ្មែរ (Sherpa-ONNX / TTS) + សំឡេងតួអង្គ (DSP)
  syncingAndMixingChunk, // ដំណាក់កាល ៥៖ តម្រឹមម៉ោងឆ្លាតវៃ និងលាយចូលកំណាត់វីដេអូ
  mergingFinalVideo,     // ដំណាក់កាល ៥៖ ផ្គុំកំណាត់វីដេអូទាំងអស់ចូលគ្នាជា MP4 តែមួយ
  completed,             // បញ្ចប់ដោយជោគជ័យ
  failed,                // មានបញ្ហា/កំហុស
  cancelled,             // អ្នកប្រើប្រាស់បានបោះបង់ដំណើរការ
}

/// បម្លែង Enum [PipelineStage] ទៅជាសារអក្សរសម្រាប់បង្ហាញលើ Progress Card
extension PipelineStageLabel on PipelineStage {
  String get displayLabel {
    switch (this) {
      case PipelineStage.idle:
        return 'Ready';
      case PipelineStage.preparingModels:
        return 'Checking offline AI models';
      case PipelineStage.splittingVideo:
        return 'Stage 1: Splitting video into 2-min chunks';
      case PipelineStage.extractingAudio:
        return 'Stage 1: Extracting 16kHz audio';
      case PipelineStage.transcribingWhisper:
        return 'Stage 2: Chinese Speech-to-Text (Whisper)';
      case PipelineStage.translatingMlKit:
        return 'Stage 3: Direct Chinese → Khmer (NLLB-200)';
      case PipelineStage.synthesizingTtsAndDsp:
        return 'Stage 4: Khmer Offline TTS + Character Voice DSP';
      case PipelineStage.syncingAndMixingChunk:
        return 'Stage 5: Smart Timing Sync & Chunk Mix';
      case PipelineStage.mergingFinalVideo:
        return 'Stage 5: Merging all chunks into final MP4';
      case PipelineStage.completed:
        return 'Completed';
      case PipelineStage.failed:
        return 'Failed';
      case PipelineStage.cancelled:
        return 'Cancelled';
    }
  }
}

/// ទិន្នន័យអក្សររត់ (Subtitle) មួយប្រយោគ និងម៉ោងបញ្ចូលសំឡេងក្នុងវីដេអូពេញ
@immutable
class SubtitleEntry {
  const SubtitleEntry({
    required this.chunkIndex,
    required this.globalStartMs,
    required this.globalEndMs,
    required this.chineseText,
    required this.khmerText,
    this.appliedSpeedRatio = 1.0,
    this.voiceKhmerName,
    this.isAutoDetectedVoice = false,
  });

  /// លេខកំណាត់វីដេអូ (Chunk) ដែលប្រយោគនេះស្ថិតនៅ (ចាប់ពី 0)
  final int chunkIndex;

  /// ម៉ោងចាប់ផ្ដើមពិតប្រាកដក្នុងវីដេអូដើមទាំងមូល (គិតជាមិល្លីវិនាទី ms)
  final int globalStartMs;

  /// ម៉ោងបញ្ចប់ពិតប្រាកដក្នុងវីដេអូដើមទាំងមូល (គិតជាមិល្លីវិនាទី ms)
  final int globalEndMs;

  /// អត្ថបទភាសាចិនដែល Whisper ស្ដាប់បាន
  final String chineseText;

  /// អត្ថបទភាសាខ្មែរដែល ML Kit បកប្រែបាន
  final String khmerText;

  /// កម្រិតបង្កើនល្បឿន `atempo` ដែល Stage 5 បានប្រើ (1.0 - 1.35x) ដើម្បីកុំឱ្យសំឡេងជាន់គ្នា
  final double appliedSpeedRatio;

  /// ឈ្មោះសំឡេងតួអង្គខ្មែរដែលបានប្រើសម្រាប់ប្រយោគនេះ (ឧ. ក្មេងប្រុស, មនុស្សចាស់ស្រី)
  final String? voiceKhmerName;

  /// ត្រឡប់ true បើសំឡេងតួអង្គត្រូវបានចាប់ដោយ Auto Voice Detector
  final bool isAutoDetectedVoice;

  /// បង្ហាញម៉ោងជាទម្រង់ `MM:SS -> MM:SS` ក្នុងតារាង Live Subtitle
  String get formattedTimeRange =>
      '${_formatMs(globalStartMs)} -> ${_formatMs(globalEndMs)}';

  static String _formatMs(int ms) {
    final Duration d = Duration(milliseconds: ms);
    final int minutes = d.inMinutes;
    final int seconds = d.inSeconds.remainder(60);
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
}

/// ព័ត៌មានវឌ្ឍនភាពពេលកំពុងដំណើរការ (ផ្ញើទៅ UI Real-time តាម Callback)
@immutable
class PipelineProgress {
  const PipelineProgress({
    required this.stage,
    required this.overallProgress,
    required this.currentChunk,
    required this.totalChunks,
    required this.statusMessage,
    this.latestSubtitle,
  });

  /// ដំណាក់កាលបច្ចុប្បន្ន
  final PipelineStage stage;

  /// ភាគរយរួមចាប់ពី `0.0` ដល់ `1.0`
  final double overallProgress;

  /// លេខ Chunk កំពុងដំណើរការ (ឧ. 2 នៃ 5)
  final int currentChunk;

  /// ចំនួន Chunk សរុបទាំងអស់
  final int totalChunks;

  /// សារបរិយាយស្ថានភាព (ឧ. "Processing Chunk 2/5...")
  final String statusMessage;

  /// ប្រយោគ Subtitle ចុងក្រោយគេដែលទើបបកប្រែ និងបញ្ចូលសំឡេងរួច
  final SubtitleEntry? latestSubtitle;
}

/// ស្ថានភាព Model Offline ក្នុងទូរស័ព្ទ (NLLB-200 + Female TTS v2 + Face/Gender + Sherpa-ONNX)
@immutable
class OfflineModelsStatus {
  const OfflineModelsStatus({
    required this.nllbTranslationReady,
    required this.femaleTtsReady,
    required this.faceGenderReady,
    required this.sherpaKhmerTtsReady,
    required this.systemKhmerTtsReady,
  });

  /// ត្រឡប់ true បើ Model បកប្រែចិន ➔ ខ្មែរ (`NLLB-200 Mobile`) មានលើម៉ាស៊ីន
  final bool nllbTranslationReady;

  /// ត្រឡប់ true បើ Model សំឡេងស្រី `khmer_tts_ls100.onnx` មានលើម៉ាស៊ីន
  final bool femaleTtsReady;

  /// ត្រឡប់ true បើ Model Scan មុខ/ភេទ (`det_10g.onnx` + `genderage.onnx`) មានលើម៉ាស៊ីន
  final bool faceGenderReady;

  /// ត្រឡប់ true បើមាន Model ONNX ប្រុស (`mms-tts` `model.onnx` + `tokens.txt`)
  final bool sherpaKhmerTtsReady;

  /// ត្រឡប់ true បើប្រព័ន្ធទូរស័ព្ទមាន Google/System TTS `km-KH` (Android)
  final bool systemKhmerTtsReady;

  /// ត្រឡប់ true លុះត្រាតែ Model ដែលត្រូវទាញយកតាម 4G/Wi-Fi ទាំងអស់រួចរាល់
  bool get translationPacksReady =>
      nllbTranslationReady && femaleTtsReady && faceGenderReady;

  /// ត្រឡប់ true បើមានម៉ាស៊ីនអានសំឡេងខ្មែរ Offline យ៉ាងតិចមួយ
  bool get khmerTtsAvailable =>
      femaleTtsReady || sherpaKhmerTtsReady || systemKhmerTtsReady;
}

/// លទ្ធផលចុងក្រោយបន្ទាប់ពីបញ្ចូលសំឡេងវីដេអូរួចរាល់
@immutable
class DubbingResult {
  const DubbingResult({
    required this.outputVideoPath,
    required this.totalDuration,
    required this.totalChunksProcessed,
    required this.subtitles,
    required this.processingDuration,
  });

  /// ទីតាំង File វីដេអូចុងក្រោយ (`final_khmer_dubbed_<id>.mp4`)
  final String outputVideoPath;

  /// រយៈពេលវីដេអូសរុប
  final Duration totalDuration;

  /// ចំនួន Chunk ២ នាទីសរុបដែលបានដំណើរការ
  final int totalChunksProcessed;

  /// បញ្ជី Subtitle ចិន ➔ ខ្មែរ ទាំងអស់ក្នុងវីដេអូ
  final List<SubtitleEntry> subtitles;

  /// រយៈពេលដែលទូរស័ព្ទប្រើដើម្បីដំណើរការចប់
  final Duration processingDuration;
}
