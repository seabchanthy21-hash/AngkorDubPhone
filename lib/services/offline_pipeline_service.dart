import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/media_information.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:ffmpeg_kit_flutter_new/stream_information.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;
import 'package:whisper_flutter_new/whisper_flutter_new.dart';

import '../models/dubbing_models.dart';
import '../models/voice_profile.dart';
import 'auto_voice_detector.dart';
import 'edge_tts_service.dart';
import 'face_gender_scanner.dart';
import 'nllb_khmer_translator.dart';

/// គំរូផ្ទៃក្នុងសម្រាប់រក្សាទុកឃ្លាចិនមួយប្រយោគ និងម៉ោងក្នុងកំណាត់ Chunk ២ នាទី
class _ChunkSpeechSegment {
  const _ChunkSpeechSegment({
    required this.startMs,
    required this.endMs,
    required this.chineseText,
    this.detectedVoice,
  });

  final int startMs;
  final int endMs;
  final String chineseText;
  final VoiceProfile? detectedVoice;

  _ChunkSpeechSegment copyWithVoice(VoiceProfile profile) {
    return _ChunkSpeechSegment(
      startMs: startMs,
      endMs: endMs,
      chineseText: chineseText,
      detectedVoice: profile,
    );
  }
}

/// គំរូផ្ទៃក្នុងសម្រាប់ File សំឡេងខ្មែរដែលបានឆ្លងកាត់ DSP និង Sync ម៉ោងរួចរាល់
class _PreparedDubClip {
  const _PreparedDubClip({
    required this.audioPath,
    required this.startMs,
  });

  final String audioPath;
  final int startMs;
}

/// ព័ត៌មានមេតាទិន្នន័យវីដេអូដែលអានចេញពី FFprobe (ប្រវែង, សំឡេង, ទំហំអេក្រង់)
class VideoProbeInfo {
  const VideoProbeInfo({
    required this.duration,
    required this.hasAudio,
    required this.audioChannels,
    required this.width,
    required this.height,
  });

  final Duration duration;
  final bool hasAudio;
  final int audioChannels;
  final int width;
  final int height;

  /// គណនាចំនួនកំណាត់ ២ នាទី (120 វិនាទី) ដែលត្រូវកាត់ដោយស្វ័យប្រវត្តិ
  int get estimatedChunkCount {
    final int totalSec = duration.inSeconds;
    if (totalSec <= 0) return 1;
    return (totalSec / OfflinePipelineService.chunkDurationSeconds).ceil();
  }
}

/// ម៉ាស៊ីនបញ្ចូលសំឡេងវីដេអូ ៥ ដំណាក់កាល ១០០% Offline (ចិន ➔ ខ្មែរ)
///
/// គោលការណ៍ការពារ RAM (OOM) និងការឡើងកម្ដៅ៖
/// - កាត់វីដេអូវែង (រហូតដល់ 10+ នាទី) ទៅជាកំណាត់តូចៗ 2 នាទី (120s)
/// - ដំណើរការម្ដងមួយកំណាត់តាមលំដាប់ (Sequential) មិនទាញទិន្នន័យទាំងអស់ចូល RAM ព្រមគ្នាទេ
/// - លុប File បណ្ដោះអាសន្ន (WAV, TTS, DSP) ចោលភ្លាមៗក្រោយបញ្ចប់កំណាត់នីមួយៗ
class OfflinePipelineService {
  OfflinePipelineService({
    WhisperModel whisperModel = WhisperModel.base,
  }) : _whisper = Whisper(
          model: whisperModel,
          // ប្រើសម្រាប់ទាញយក ggml-base.bin តែម្ដងគត់ពេលបើកដំបូង បើមិនទាន់មានក្នុងទូរស័ព្ទ
          downloadHost: 'https://huggingface.co/ggerganov/whisper.cpp/resolve/main',
        );

  /// ប្រវែងកំណាត់វីដេអូនីមួយៗ = ១២០ វិនាទី (២ នាទី)
  static const int chunkDurationSeconds = 120;

  /// កម្រិតបង្កើនល្បឿនអតិបរមាសម្រាប់ Smart Timing Sync (1.35x ដើម្បីកុំឱ្យសំឡេងញាប់ពិបាកស្ដាប់)
  static const double maxSmartSyncAtempo = 1.35;

  /// គម្លាតសុវត្ថិភាព 45ms មុនប្រយោគបន្ទាប់ ដើម្បីកុំឱ្យសំឡេងបញ្ចូលជាន់គ្នា
  static const int overlapGuardBufferMs = 45;

  /// ចំនួន File សំឡេងអតិបរមាក្នុងមួយជុំនៃ `amix` ដើម្បីកុំឱ្យលើសកម្រិត Buffer របស់ FFmpeg
  static const int amixBatchSize = 20;

  final Whisper _whisper;
  final FlutterTts _flutterTts = FlutterTts();
  final NllbKhmerTranslator _nllbTranslator = NllbKhmerTranslator();
  final EdgeTtsService _edgeTts = EdgeTtsService();
  final FaceGenderScanner _faceScanner = FaceGenderScanner();
  final AutoVoiceDetector _autoVoiceDetector = AutoVoiceDetector();

  bool _isCancelled = false;
  bool _ttsConfigured = false;
  bool _sherpaBindingsInitialized = false;

  /// បញ្ឈប់ដំណើរការបញ្ចូលសំឡេងភ្លាមៗ និងផ្ដាច់ FFmpeg ដែលកំពុងរត់
  Future<void> cancel() async {
    _isCancelled = true;
    await FFmpegKit.cancel();
  }

  /// លុប Model ចាស់ `khmer_female_v2/` (109 MB) ចេញពីទូរស័ព្ទដើម្បីសន្សំ Storage
  Future<void> _cleanupLegacyFemaleModel() async {
    try {
      final Directory supportDir = await getApplicationSupportDirectory();
      final Directory legacyDir = Directory(
        p.join(supportDir.path, 'angkordub_models', 'khmer_female_v2'),
      );
      if (await legacyDir.exists()) {
        await legacyDir.delete(recursive: true);
      }
    } catch (_) {}
  }

  /// ពិនិត្យស្ថានភាព Model AI ទាំងអស់ក្នុងទូរស័ព្ទ (NLLB-200, Face/Gender, Sherpa-ONNX #06)
  Future<OfflineModelsStatus> checkOfflineModelsStatus() async {
    await _cleanupLegacyFemaleModel();
    final bool nllbReady = await _nllbTranslator.isModelDownloaded();
    final bool faceReady = await _faceScanner.isModelDownloaded();
    final bool sherpaReady = await _ensureSherpaKhmerModelFiles() != null;
    final bool systemTtsReady = await _isSystemKhmerTtsAvailable();

    return OfflineModelsStatus(
      nllbTranslationReady: nllbReady,
      faceGenderReady: faceReady,
      sherpaKhmerTtsReady: sherpaReady,
      systemKhmerTtsReady: systemTtsReady,
    );
  }

  /// ទាញយក Model AI ដែលខ្វះទាំងអស់ (NLLB-200 + Face/Gender)
  /// តាម Dart HttpClient ដែលដំណើរការបាន **ទាំង 4G/5G Mobile Data និង Wi-Fi**
  Future<OfflineModelsStatus> ensureOfflineTranslationModels({
    void Function(String message, double? progress)? onStatus,
  }) async {
    await _cleanupLegacyFemaleModel();

    if (!await _nllbTranslator.isModelDownloaded()) {
      await _nllbTranslator.downloadModelsIfNeeded(
        onProgress: (ModelDownloadProgress p) {
          final String mbText =
              '${p.downloadedMb.toStringAsFixed(0)}/${p.totalMb.toStringAsFixed(0)} MB';
          final int pct = (p.fraction * 100).round();
          onStatus?.call(
            'Downloading 1/2 NLLB-200 zh→km ($mbText • $pct%)...',
            p.fraction * 0.88,
          );
        },
      );
    }

    if (!await _faceScanner.isModelDownloaded()) {
      await _faceScanner.downloadModelsIfNeeded(
        onProgress: (ModelDownloadProgress p) {
          final String mbText =
              '${p.downloadedMb.toStringAsFixed(0)}/${p.totalMb.toStringAsFixed(0)} MB';
          final int pct = (p.fraction * 100).round();
          onStatus?.call(
            'Downloading 2/2 Face & Gender AI ($mbText • $pct%)...',
            0.88 + p.fraction * 0.12,
          );
        },
      );
    }

    return checkOfflineModelsStatus();
  }

  /// គណនាទំហំ Model ដែលទាញយកទុកក្នុងទូរស័ព្ទសរុប (MB)
  Future<double> getDownloadedModelsSizeMb() async {
    final int nllb = await _nllbTranslator.getDownloadedBytes();
    final int face = await _faceScanner.getDownloadedBytes();
    return (nllb + face) / (1024 * 1024);
  }

  /// លុប File Cache បណ្ដោះអាសន្ន (`angkordub_*`) ដើម្បីសម្អាតទំហំផ្ទុក
  Future<int> clearTemporaryCache() async {
    int deletedCount = 0;
    final Directory tempRoot = await getTemporaryDirectory();
    if (!await tempRoot.exists()) return 0;
    await for (final FileSystemEntity entity in tempRoot.list()) {
      final String name = p.basename(entity.path);
      if (entity is Directory && name.startsWith('angkordub_')) {
        await _safeDeleteDir(entity);
        deletedCount++;
      }
    }
    return deletedCount;
  }

  /// ប្រើ FFprobe អានព័ត៌មានលម្អិតរបស់វីដេអូ (ប្រវែង, ចំនួន Channel សំឡេង, ទំហំរូបភាព)
  Future<VideoProbeInfo> probeVideoInfo(String videoPath) async {
    final session = await FFprobeKit.getMediaInformation(videoPath);
    final MediaInformation? info = await session.getMediaInformation();
    if (info == null) {
      throw StateError('Unable to read media metadata for: $videoPath');
    }

    final double seconds =
        double.tryParse(info.getDuration() ?? '') ?? 0.0;
    bool hasAudio = false;
    int audioChannels = 2;
    int width = 0;
    int height = 0;

    // ពិនិត្យ Stream នីមួយៗក្នុងវីដេអូ (Video Stream និង Audio Stream)
    for (final StreamInformation stream in info.getStreams()) {
      final String? type = stream.getType();
      if (type == 'video' && width == 0) {
        width = stream.getWidth() ?? 0;
        height = stream.getHeight() ?? 0;
      } else if (type == 'audio' && !hasAudio) {
        hasAudio = true;
        final Map<dynamic, dynamic>? props = stream.getAllProperties();
        final dynamic rawChannels = props?['channels'];
        if (rawChannels is int && rawChannels > 0) {
          audioChannels = rawChannels;
        } else if (rawChannels is String) {
          audioChannels = int.tryParse(rawChannels) ?? 2;
        }
      }
    }

    return VideoProbeInfo(
      duration: Duration(milliseconds: (seconds * 1000).round()),
      hasAudio: hasAudio,
      audioChannels: audioChannels,
      width: width,
      height: height,
    );
  }

  /// មុខងារមេសម្រាប់ដំណើរការបញ្ចូលសំឡេងវីដេអូទាំង ៥ ដំណាក់កាលពីដើមដល់ចប់
  Future<DubbingResult> processVideo({
    required String inputVideoPath,
    required VoiceProfile voiceProfile,
    required bool removeOriginalVocals,
    bool autoDetectVoice = false,
    bool enableFaceScan = true,
    bool useOnlineEdgeTts = true,
    int edgeTtsRatePercent = 0,
    required void Function(PipelineProgress progress) onProgress,
  }) async {
    _isCancelled = false;
    final Stopwatch totalStopwatch = Stopwatch()..start();

    // បង្កើត Folder បណ្ដោះអាសន្នក្នុង Temp Directory និង Folder លទ្ធផលក្នុង Documents
    final Directory tempRoot = await getTemporaryDirectory();
    final Directory docsDir = await getApplicationDocumentsDirectory();
    final String jobId = DateTime.now().millisecondsSinceEpoch.toString();
    final Directory jobDir = Directory(p.join(tempRoot.path, 'angkordub_$jobId'));
    final Directory rawChunksDir = Directory(p.join(jobDir.path, 'raw_chunks'));
    final Directory dubbedChunksDir =
        Directory(p.join(jobDir.path, 'dubbed_chunks'));
    final Directory outputDir = Directory(p.join(docsDir.path, 'AngkorDubOutputs'));

    await rawChunksDir.create(recursive: true);
    await dubbedChunksDir.create(recursive: true);
    await outputDir.create(recursive: true);

    sherpa_onnx.OfflineTts? sherpaTts;
    final List<SubtitleEntry> allSubtitles = <SubtitleEntry>[];

    try {
      // ------------------------------------------------------------------
      // មុនចាប់ផ្ដើម៖ ពិនិត្យ/ទាញយក NLLB-200 (ចិន ➔ ខ្មែរ ដោយផ្ទាល់) និងរៀបចំ TTS ខ្មែរ
      // ------------------------------------------------------------------
      onProgress(
        const PipelineProgress(
          stage: PipelineStage.preparingModels,
          overallProgress: 0.02,
          currentChunk: 0,
          totalChunks: 0,
          statusMessage: 'Checking offline NLLB-200 & Khmer TTS engines...',
        ),
      );

      await ensureOfflineTranslationModels(
        onStatus: (String msg, double? dlFrac) => onProgress(
          PipelineProgress(
            stage: PipelineStage.preparingModels,
            overallProgress: dlFrac != null ? (0.02 + dlFrac * 0.04) : 0.03,
            currentChunk: 0,
            totalChunks: 0,
            statusMessage: msg,
          ),
        ),
      );
      _throwIfCancelled();

      await _nllbTranslator.init();
      if (autoDetectVoice && enableFaceScan) {
        await _faceScanner.init();
      }

      sherpaTts = await _createSherpaKhmerTtsIfAvailable();
      if (sherpaTts == null) {
        final bool systemReady = await _isSystemKhmerTtsAvailable();
        if (!systemReady && !useOnlineEdgeTts) {
          throw StateError(
            'No Khmer TTS engine found (enable Online Edge-TTS or bundle Sherpa-ONNX).',
          );
        }
        if (systemReady) {
          await _configureSystemKhmerTts();
        }
      }

      final VideoProbeInfo sourceInfo = await probeVideoInfo(inputVideoPath);
      if (sourceInfo.duration <= Duration.zero) {
        throw StateError('Selected video has zero or unreadable duration.');
      }

      // ------------------------------------------------------------------
      // ដំណាក់កាលទី ១៖ កាត់វីដេអូជាកំណាត់ ២ នាទី ដោយមិន Encode វីដេអូឡើងវិញ (-c copy)
      // ------------------------------------------------------------------
      onProgress(
        const PipelineProgress(
          stage: PipelineStage.splittingVideo,
          overallProgress: 0.06,
          currentChunk: 0,
          totalChunks: 0,
          statusMessage: 'Splitting video into 2-minute chunks...',
        ),
      );

      final List<File> rawChunkFiles = await _splitIntoTwoMinuteChunks(
        inputVideoPath: inputVideoPath,
        rawChunksDir: rawChunksDir,
      );
      _throwIfCancelled();

      final int totalChunks = rawChunkFiles.length;
      final List<String> dubbedChunkPaths = <String>[];
      int cumulativeOffsetMs = 0;

      // ------------------------------------------------------------------
      // រត់ Loop ដំណើរការម្ដងមួយ Chunk ដើម្បីកុំឱ្យពេញ RAM លើ iPhone 6GB / Android 8GB
      // ------------------------------------------------------------------
      for (int i = 0; i < totalChunks; i++) {
        _throwIfCancelled();
        final int chunkNum = i + 1;
        final File chunkFile = rawChunkFiles[i];
        final Directory chunkWorkDir =
            Directory(p.join(jobDir.path, 'chunk_work_$i'));
        await chunkWorkDir.create(recursive: true);

        final VideoProbeInfo chunkInfo = await probeVideoInfo(chunkFile.path);
        final int chunkDurationMs =
            chunkInfo.duration.inMilliseconds.clamp(100, 3600000);

        try {
          // អនុគមន៍ជំនួយគណនាភាគរយវឌ្ឍនភាពក្នុង Chunk នីមួយៗ (ចន្លោះ 8% ដល់ 94%)
          double chunkProgress(double subFraction) {
            const double startBand = 0.08;
            const double span = 0.86;
            return (startBand + ((i + subFraction) / totalChunks) * span)
                .clamp(0.0, 0.95);
          }

          // ដំណាក់កាលទី ១B៖ ដកសំឡេង 16kHz Mono WAV (សម្រាប់ Whisper) + ភ្លេង Background (បើបើក)
          onProgress(
            PipelineProgress(
              stage: PipelineStage.extractingAudio,
              overallProgress: chunkProgress(0.10),
              currentChunk: chunkNum,
              totalChunks: totalChunks,
              statusMessage:
                  'Processing Chunk $chunkNum/$totalChunks: Extracting audio...',
            ),
          );

          final String? speechWavPath = chunkInfo.hasAudio
              ? await _extract16kMonoWav(
                  chunkVideoPath: chunkFile.path,
                  outputWavPath: p.join(chunkWorkDir.path, 'speech_16k.wav'),
                )
              : null;
          _throwIfCancelled();

          String? backgroundBedPath;
          if (removeOriginalVocals && chunkInfo.hasAudio) {
            backgroundBedPath = await _extractVocalSuppressedBackground(
              chunkVideoPath: chunkFile.path,
              outputWavPath: p.join(chunkWorkDir.path, 'bg_bed.wav'),
              audioChannels: chunkInfo.audioChannels,
            );
            _throwIfCancelled();
          }

          // ដំណាក់កាលទី ២៖ ប្រើ Whisper.cpp ស្ដាប់សំឡេងចិនចេញជាអក្សរ និងម៉ោង
          List<_ChunkSpeechSegment> chineseSegments = <_ChunkSpeechSegment>[];
          if (speechWavPath != null) {
            onProgress(
              PipelineProgress(
                stage: PipelineStage.transcribingWhisper,
                overallProgress: chunkProgress(0.28),
                currentChunk: chunkNum,
                totalChunks: totalChunks,
                statusMessage:
                    'Processing Chunk $chunkNum/$totalChunks: Whisper Chinese ASR...',
              ),
            );

            chineseSegments = await _transcribeChunkChinese(
              wavPath: speechWavPath,
              chunkDurationMs: chunkDurationMs,
            );

            // បើបើក Auto Match Voice៖ Scan មុខតួអង្គ (បើបើក) + វិភាគ Pitch/F0 សំឡេងដើម ដើម្បីចាប់ភេទប្រុស/ស្រី
            if (autoDetectVoice && chineseSegments.isNotEmpty) {
              final List<_ChunkSpeechSegment> classified =
                  <_ChunkSpeechSegment>[];
              for (int segIdx = 0; segIdx < chineseSegments.length; segIdx++) {
                final _ChunkSpeechSegment seg = chineseSegments[segIdx];
                FaceScanResult? faceScan;
                if (enableFaceScan) {
                  final String framePath = p.join(
                    chunkWorkDir.path,
                    'face_probe_$segIdx.jpg',
                  );
                  final double midSec = ((seg.startMs + seg.endMs) / 2000.0)
                      .clamp(0.0, (chunkDurationMs / 1000.0) - 0.05);
                  final bool extracted = await _extractVideoFrameForFaceScan(
                    chunkVideoPath: chunkFile.path,
                    timestampSec: midSec,
                    outputJpegPath: framePath,
                  );
                  if (extracted) {
                    faceScan = await _faceScanner.scanImageFile(framePath);
                    await _safeDeleteFile(framePath);
                  }
                }

                final VoiceProfile detected =
                    await _autoVoiceDetector.detectWithAudioAndFace(
                  wavPath: speechWavPath,
                  startMs: seg.startMs,
                  endMs: seg.endMs,
                  faceScan: faceScan,
                  fallbackProfile: voiceProfile,
                );
                classified.add(seg.copyWithVoice(detected));
              }
              chineseSegments = classified;
            }

            // លុប WAV 16kHz ចោលភ្លាមៗក្រោយ Whisper & AutoVoiceDetector រួចរាល់ ដើម្បីសន្សំទំហំ
            await _safeDeleteFile(speechWavPath);
          }
          _throwIfCancelled();

          // ដំណាក់កាលទី ៣ និង ៤៖ បកប្រែ (ML Kit) + អានជាសំឡេងខ្មែរ (TTS) + កែសំឡេងតួអង្គ (DSP)
          final List<_PreparedDubClip> preparedClips = <_PreparedDubClip>[];

          for (int s = 0; s < chineseSegments.length; s++) {
            _throwIfCancelled();
            final _ChunkSpeechSegment seg = chineseSegments[s];
            final double segFrac = chineseSegments.isEmpty
                ? 0.0
                : (s + 1) / chineseSegments.length;

            // ដំណាក់កាលទី ៣៖ បកប្រែ ចិន ➔ ខ្មែរ ដោយផ្ទាល់ ១ តង់ (NLLB-200 Mobile)
            onProgress(
              PipelineProgress(
                stage: PipelineStage.translatingMlKit,
                overallProgress: chunkProgress(0.35 + segFrac * 0.20),
                currentChunk: chunkNum,
                totalChunks: totalChunks,
                statusMessage:
                    'Processing Chunk $chunkNum/$totalChunks: Translating line ${s + 1}/${chineseSegments.length}...',
              ),
            );

            final String rawKhmer = await _nllbTranslator.translateChineseToKhmer(
              seg.chineseText,
              maxNewTokens: 96,
            );
            final String khmerText = _cleanKhmerTextForDubbing(rawKhmer);
            if (khmerText.isEmpty) continue;

            final VoiceProfile activeVoice = seg.detectedVoice ?? voiceProfile;

            // ដំណាក់កាលទី ៤៖
            // ១) បើបើក Online Edge-TTS៖ ប្រើ ពិសិដ្ឋ (ប្រុស) ឬ ស្រីម៉ុម (ស្រី) ដោយឥតប្រើ API Key
            // ២) បើគ្មានអ៊ីនធឺណិត / បិទ Online៖ Fallback ទៅប្រើតែសំឡេងប្រុស #06 (Offline Sherpa-ONNX mms-tts)
            onProgress(
              PipelineProgress(
                stage: PipelineStage.synthesizingTtsAndDsp,
                overallProgress: chunkProgress(0.55 + segFrac * 0.25),
                currentChunk: chunkNum,
                totalChunks: totalChunks,
                statusMessage:
                    'Processing Chunk $chunkNum/$totalChunks: Synthesizing ${activeVoice.khmerName} (${s + 1}/${chineseSegments.length})...',
              ),
            );

            final String edgeMp3Path =
                p.join(chunkWorkDir.path, 'tts_edge_$s.mp3');
            final String dspWavPath =
                p.join(chunkWorkDir.path, 'tts_dsp_$s.wav');

            bool preparedDsp = false;
            if (useOnlineEdgeTts) {
              final bool edgeOk = await _edgeTts.synthesizeToMp3(
                text: khmerText,
                voiceName: activeVoice.edgeVoiceName,
                outputMp3Path: edgeMp3Path,
                ratePercent: edgeTtsRatePercent,
              );
              if (edgeOk) {
                preparedDsp = await _convertEdgeMp3ToStereo44kWav(
                  inputMp3Path: edgeMp3Path,
                  outputWavPath: dspWavPath,
                );
              }
              await _safeDeleteFile(edgeMp3Path);
            }

            bool usedOfflineFallback = false;
            if (!preparedDsp) {
              final bool usingSystemIosTts =
                  sherpaTts == null && Platform.isIOS;
              final String rawTtsExt = usingSystemIosTts ? 'caf' : 'wav';
              final String rawTtsPath =
                  p.join(chunkWorkDir.path, 'tts_raw_$s.$rawTtsExt');

              final bool ttsOk = await _synthesizeOfflineMaleSpeech(
                text: khmerText,
                outputPath: rawTtsPath,
                sherpaTts: sherpaTts,
              );
              if (!ttsOk) continue;

              final bool dspOk = await _applyCharacterVoiceDsp(
                inputPath: rawTtsPath,
                outputPath: dspWavPath,
                profile: VoiceProfile.male,
              );
              await _safeDeleteFile(rawTtsPath);
              if (!dspOk) continue;
              usedOfflineFallback = true;
            }

            // ដំណាក់កាលទី ៥A៖ Smart Timing Sync (បង្កើនល្បឿន <= 1.35x + កាត់កុំឱ្យជាន់គ្នា)
            final int nextStartMs = (s + 1 < chineseSegments.length)
                ? chineseSegments[s + 1].startMs
                : chunkDurationMs;
            final String syncedWavPath =
                p.join(chunkWorkDir.path, 'tts_synced_$s.wav');

            final double appliedSpeed = await _applySmartTimingSync(
              dspWavPath: dspWavPath,
              outputSyncedPath: syncedWavPath,
              slotStartMs: seg.startMs,
              slotEndMs: seg.endMs,
              nextSlotStartMs: nextStartMs,
            );
            await _safeDeleteFile(dspWavPath);

            if (await File(syncedWavPath).exists()) {
              preparedClips.add(
                _PreparedDubClip(
                  audioPath: syncedWavPath,
                  startMs: seg.startMs,
                ),
              );

              final SubtitleEntry entry = SubtitleEntry(
                chunkIndex: i,
                globalStartMs: cumulativeOffsetMs + seg.startMs,
                globalEndMs: cumulativeOffsetMs + seg.endMs,
                chineseText: seg.chineseText,
                khmerText: khmerText,
                appliedSpeedRatio: appliedSpeed,
                voiceKhmerName: usedOfflineFallback
                    ? 'ប្រុស #06 (Offline)'
                    : activeVoice.khmerName,
                isAutoDetectedVoice: autoDetectVoice && seg.detectedVoice != null,
              );
              allSubtitles.add(entry);

              // បញ្ជូន Subtitle ថ្មីទៅកាន់ UI ភ្លាមៗសម្រាប់ Live Preview
              onProgress(
                PipelineProgress(
                  stage: PipelineStage.synthesizingTtsAndDsp,
                  overallProgress: chunkProgress(0.55 + segFrac * 0.25),
                  currentChunk: chunkNum,
                  totalChunks: totalChunks,
                  statusMessage:
                      'Processing Chunk $chunkNum/$totalChunks: Dubbed ${s + 1}/${chineseSegments.length} lines',
                  latestSubtitle: entry,
                ),
              );
            }
          }

          // ដំណាក់កាលទី ៥B៖ ដាក់សំឡេងតាមម៉ោង (`adelay`) លាយបញ្ចូលគ្នា (`amix`) និងផ្គុំចូលវីដេអូ Chunk
          onProgress(
            PipelineProgress(
              stage: PipelineStage.syncingAndMixingChunk,
              overallProgress: chunkProgress(0.88),
              currentChunk: chunkNum,
              totalChunks: totalChunks,
              statusMessage:
                  'Processing Chunk $chunkNum/$totalChunks: Mixing audio & video...',
            ),
          );

          final String finalChunkAudioPath =
              p.join(chunkWorkDir.path, 'chunk_dubbed_audio.m4a');
          await _buildChunkDubbedAudioTrack(
            clips: preparedClips,
            backgroundBedPath: backgroundBedPath,
            chunkDurationMs: chunkDurationMs,
            workDir: chunkWorkDir,
            outputAudioPath: finalChunkAudioPath,
          );

          final String dubbedChunkVideoPath =
              p.join(dubbedChunksDir.path, 'dubbed_chunk_${i.toString().padLeft(3, '0')}.mp4');
          await _muxAudioIntoChunkVideo(
            chunkVideoPath: chunkFile.path,
            dubbedAudioPath: finalChunkAudioPath,
            outputChunkPath: dubbedChunkVideoPath,
          );

          dubbedChunkPaths.add(dubbedChunkVideoPath);
          cumulativeOffsetMs += chunkDurationMs;
        } finally {
          // សម្អាត RAM & Cache សំខាន់បំផុត៖
          // លុប File បណ្ដោះអាសន្នទាំងអស់របស់ Chunk នេះភ្លាមៗមុនបន្តទៅ Chunk បន្ទាប់
          await _safeDeleteDir(chunkWorkDir);
          await _safeDeleteFile(chunkFile.path);
          PaintingBinding.instance.imageCache.clear();
        }
      }

      // ------------------------------------------------------------------
      // ដំណាក់កាលទី ៥C៖ តភ្ជាប់កំណាត់វីដេអូទាំងអស់ទៅជា final_khmer_dubbed.mp4
      // ------------------------------------------------------------------
      _throwIfCancelled();
      onProgress(
        PipelineProgress(
          stage: PipelineStage.mergingFinalVideo,
          overallProgress: 0.96,
          currentChunk: totalChunks,
          totalChunks: totalChunks,
          statusMessage: 'Merging $totalChunks chunks into final_khmer_dubbed.mp4...',
        ),
      );

      final String finalOutputPath = p.join(
        outputDir.path,
        'final_khmer_dubbed_$jobId.mp4',
      );
      await _concatenateDubbedChunks(
        dubbedChunkPaths: dubbedChunkPaths,
        concatListPath: p.join(jobDir.path, 'concat_list.txt'),
        outputVideoPath: finalOutputPath,
      );

      totalStopwatch.stop();
      onProgress(
        PipelineProgress(
          stage: PipelineStage.completed,
          overallProgress: 1.0,
          currentChunk: totalChunks,
          totalChunks: totalChunks,
          statusMessage: 'Dubbing complete! Ready for preview and export.',
        ),
      );

      return DubbingResult(
        outputVideoPath: finalOutputPath,
        totalDuration: sourceInfo.duration,
        totalChunksProcessed: totalChunks,
        subtitles: List<SubtitleEntry>.unmodifiable(allSubtitles),
        processingDuration: totalStopwatch.elapsed,
      );
    } finally {
      // ដោះលែង Native Memory របស់ Sherpa-ONNX, NLLB-200, Face Scanner និងលុប Temp
      sherpaTts?.free();
      await _nllbTranslator.release();
      await _faceScanner.release();
      await _safeDeleteDir(jobDir);
    }
  }

  // ========================================================================
  // ផ្នែកដំណាក់កាលទី ១៖ កាត់វីដេអូ ២ នាទី និងដកសំឡេង
  // ========================================================================

  Future<List<File>> _splitIntoTwoMinuteChunks({
    required String inputVideoPath,
    required Directory rawChunksDir,
  }) async {
    final String pattern = p.join(rawChunksDir.path, 'chunk_%03d.mp4');

    // វិធីលឿនបំផុត៖ ចម្លង Stream ដោយត្រង់ (`-c copy`) និង Reset ម៉ោង Chunk នីមួយៗពី 0
    final String copyCmd =
        '-y -i ${_q(inputVideoPath)} -c copy -map 0:v:0 -map 0:a:0? '
        '-f segment -segment_time $chunkDurationSeconds '
        '-reset_timestamps 1 -avoid_negative_ts make_zero ${_q(pattern)}';

    bool ok = await _runFfmpeg(copyCmd);

    // ផ្លូវបម្រុង៖ បើវីដេអូ MKV/MOV មានសំឡេងប្រភេទ PCM/Vorbis ដែលដាក់ចូល MP4 ត្រង់មិនបាន
    // យើងរក្សា Video Stream ដដែល (`-c:v copy`) ហើយបម្លែងតែសំឡេងទៅ AAC
    if (!ok) {
      await _clearDirectoryContents(rawChunksDir);
      final String audioAacFallbackCmd =
          '-y -i ${_q(inputVideoPath)} -c:v copy -c:a aac -b:a 192k '
          '-map 0:v:0 -map 0:a:0? -f segment -segment_time $chunkDurationSeconds '
          '-reset_timestamps 1 -avoid_negative_ts make_zero ${_q(pattern)}';
      ok = await _runFfmpeg(audioAacFallbackCmd);
    }

    if (!ok) {
      throw StateError('FFmpeg failed to split video into 2-minute chunks.');
    }

    final List<File> chunks = rawChunksDir
        .listSync()
        .whereType<File>()
        .where((File f) => f.path.endsWith('.mp4'))
        .toList()
      ..sort((File a, File b) => a.path.compareTo(b.path));

    if (chunks.isEmpty) {
      throw StateError('No video chunks were produced during splitting.');
    }
    return chunks;
  }

  /// ទាញយកសំឡេង 16kHz Mono PCM WAV (`-ar 16000 -ac 1`) ដែលជាទម្រង់តម្រូវរបស់ Whisper.cpp
  Future<String?> _extract16kMonoWav({
    required String chunkVideoPath,
    required String outputWavPath,
  }) async {
    final String cmd =
        '-y -i ${_q(chunkVideoPath)} -vn -ar 16000 -ac 1 -c:a pcm_s16le ${_q(outputWavPath)}';
    final bool ok = await _runFfmpeg(cmd);
    if (!ok || !await File(outputWavPath).exists()) {
      return null;
    }
    return outputWavPath;
  }

  /// បន្ថយសំឡេងនិយាយចិន (Center-Channel Suppression) ដោយរក្សាភ្លេង Background (BGM)
  /// - បើ Stereo (>= 2 ch): ប្រើ `stereotools=mlev=0.08` កាត់សំឡេងកណ្ដាល + EQ កាត់ប្រេកង់និយាយ
  /// - បើ Mono (1 ch): ប្រើ EQ Notch កាត់តំបន់ប្រេកង់សំឡេងមនុស្ស (450Hz - 2600Hz)
  Future<String?> _extractVocalSuppressedBackground({
    required String chunkVideoPath,
    required String outputWavPath,
    required int audioChannels,
  }) async {
    final String filter = audioChannels >= 2
        ? 'aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo,'
            'stereotools=mlev=0.08:slev=1.0,'
            'equalizer=f=1000:width_type=h:width=1600:g=-12,'
            'equalizer=f=2800:t=q:w=1.4:g=-10,'
            'volume=0.80'
        : 'aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo,'
            'equalizer=f=450:t=q:w=1.0:g=-8,'
            'equalizer=f=1200:t=q:w=1.2:g=-14,'
            'equalizer=f=2600:t=q:w=1.4:g=-12,'
            'volume=0.80';

    final String cmd =
        '-y -i ${_q(chunkVideoPath)} -vn -af ${_q(filter)} -c:a pcm_s16le ${_q(outputWavPath)}';
    final bool ok = await _runFfmpeg(cmd);
    if (!ok || !await File(outputWavPath).exists()) {
      return null;
    }
    return outputWavPath;
  }

  // ========================================================================
  // ផ្នែកដំណាក់កាលទី ២៖ ស្ដាប់សំឡេងចិន Offline ដោយ Whisper
  // ========================================================================

  Future<List<_ChunkSpeechSegment>> _transcribeChunkChinese({
    required String wavPath,
    required int chunkDurationMs,
  }) async {
    // កំណត់ `language: 'zh'`, `isTranslate: false` (យកអក្សរចិនដើម), និង `isNoTimestamps: false`
    final WhisperTranscribeResponse response = await _whisper.transcribe(
      transcribeRequest: TranscribeRequest(
        audio: wavPath,
        language: 'zh',
        isTranslate: false,
        isNoTimestamps: false,
        splitOnWord: false,
      ),
    );

    final List<_ChunkSpeechSegment> results = <_ChunkSpeechSegment>[];
    final List<WhisperTranscribeSegment>? rawSegments = response.segments;

    if (rawSegments != null && rawSegments.isNotEmpty) {
      for (final WhisperTranscribeSegment seg in rawSegments) {
        final String cleaned = _cleanChineseTranscript(seg.text);
        if (cleaned.isEmpty) continue;

        final int startMs = seg.fromTs.inMilliseconds.clamp(0, chunkDurationMs);
        int endMs = seg.toTs.inMilliseconds.clamp(0, chunkDurationMs);
        if (endMs <= startMs) {
          endMs = (startMs + 1200).clamp(0, chunkDurationMs);
        }

        results.add(
          _ChunkSpeechSegment(
            startMs: startMs,
            endMs: endMs,
            chineseText: cleaned,
          ),
        );
      }
      return results;
    }

    // ករណីបម្រុងបើ Model ត្រឡប់អត្ថបទរួមតែមួយដោយគ្មាន Segment
    final String fallbackText = _cleanChineseTranscript(response.text);
    if (fallbackText.isNotEmpty) {
      results.add(
        _ChunkSpeechSegment(
          startMs: 0,
          endMs: chunkDurationMs,
          chineseText: fallbackText,
        ),
      );
    }
    return results;
  }

  /// សម្អាតស្លាកសម្គាល់របស់ Whisper ដូចជា [音乐] ឬ (字幕) និងសញ្ញាវណ្ណយុត្តទទេ
  String _cleanChineseTranscript(String raw) {
    final String trimmed = raw
        .replaceAll(RegExp(r'\[[^\]]*\]'), '')
        .replaceAll(RegExp(r'\([^\)]*\)'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (trimmed.isEmpty) return '';
    if (RegExp(r'^[\p{P}\p{S}\s]+$', unicode: true).hasMatch(trimmed)) {
      return '';
    }
    return trimmed;
  }

  // ========================================================================
  // ផ្នែកដំណាក់កាលទី ៣ & ៤៖ សម្រួលអត្ថបទខ្មែរ, TTS ខ្មែរ និង FFmpeg DSP
  // ========================================================================

  /// សម្អាតអក្សរខ្មែរ និងបន្ថែមដកឃ្លាក្រោយសញ្ញាខណ្ឌ (។) ឱ្យម៉ាស៊ីន TTS អានមានចង្វាក់ធម្មជាតិ
  String _cleanKhmerTextForDubbing(String rawKhmer) {
    return rawKhmer
        .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
        .replaceAll(RegExp(r'\[[^\]]*\]'), '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .replaceAll('។', '។ ')
        .trim();
  }

  /// ពិនិត្យ និងចម្លង Model Khmer VITS (`model.onnx`, `tokens.txt`) ពី Assets ទៅក្នុង
  /// Application Support Directory ដើម្បីឱ្យ Native Sherpa-ONNX C++ អាចអាន Path បានផ្ទាល់
  Future<({String modelPath, String tokensPath})?> _ensureSherpaKhmerModelFiles() async {
    final Directory supportDir = await getApplicationSupportDirectory();
    final Directory ttsDir = Directory(p.join(supportDir.path, 'khmer_tts'));
    if (!await ttsDir.exists()) {
      await ttsDir.create(recursive: true);
    }

    final File modelFile = File(p.join(ttsDir.path, 'model.onnx'));
    final File tokensFile = File(p.join(ttsDir.path, 'tokens.txt'));

    if (!await modelFile.exists()) {
      final bool copied = await _copyAssetIfExists(
        'assets/khmer_tts/model.onnx',
        modelFile,
      );
      if (!copied) return null;
    }

    if (!await tokensFile.exists()) {
      final bool copied = await _copyAssetIfExists(
        'assets/khmer_tts/tokens.txt',
        tokensFile,
      );
      if (!copied) return null;
    }

    if (await modelFile.length() < 1024 || await tokensFile.length() == 0) {
      return null;
    }
    return (modelPath: modelFile.path, tokensPath: tokensFile.path);
  }

  Future<bool> _copyAssetIfExists(String assetKey, File destination) async {
    try {
      final ByteData data = await rootBundle.load(assetKey);
      final Uint8List bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      await destination.writeAsBytes(bytes, flush: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// បង្កើតម៉ាស៊ីន Sherpa-ONNX OfflineTts ប្រសិនបើមាន Model ខ្មែរ (`model.onnx` + `tokens.txt`)
  Future<sherpa_onnx.OfflineTts?> _createSherpaKhmerTtsIfAvailable() async {
    final files = await _ensureSherpaKhmerModelFiles();
    if (files == null) return null;

    if (!_sherpaBindingsInitialized) {
      sherpa_onnx.initBindings();
      _sherpaBindingsInitialized = true;
    }

    final sherpa_onnx.OfflineTtsConfig config = sherpa_onnx.OfflineTtsConfig(
      model: sherpa_onnx.OfflineTtsModelConfig(
        vits: sherpa_onnx.OfflineTtsVitsModelConfig(
          model: files.modelPath,
          tokens: files.tokensPath,
        ),
        numThreads: 2,
        provider: 'cpu',
      ),
    );
    return sherpa_onnx.OfflineTts(config);
  }

  Future<bool> _isSystemKhmerTtsAvailable() async {
    try {
      final dynamic kmKh = await _flutterTts.isLanguageAvailable('km-KH');
      if (kmKh == true || kmKh == 1) return true;
      final dynamic km = await _flutterTts.isLanguageAvailable('km');
      return km == true || km == 1;
    } catch (_) {
      return false;
    }
  }

  /// កំណត់ម៉ាស៊ីន System TTS ជាជម្រើសបម្រុងលើ Android (`km-KH`)
  Future<void> _configureSystemKhmerTts() async {
    if (_ttsConfigured) return;

    await _flutterTts.awaitSynthCompletion(true);
    if (Platform.isIOS) {
      await _flutterTts.setSharedInstance(true);
      await _flutterTts.setIosAudioCategory(
        IosTextToSpeechAudioCategory.playback,
        <IosTextToSpeechAudioCategoryOptions>[
          IosTextToSpeechAudioCategoryOptions.mixWithOthers,
        ],
      );
    }

    final dynamic kmKhAvailable = await _flutterTts.isLanguageAvailable('km-KH');
    final String lang = (kmKhAvailable == true || kmKhAvailable == 1)
        ? 'km-KH'
        : 'km';
    await _flutterTts.setLanguage(lang);
    await _flutterTts.setSpeechRate(0.5);
    await _flutterTts.setPitch(1.0);
    await _flutterTts.setVolume(1.0);
    _ttsConfigured = true;
  }

  /// បម្លែង MP3 ពី Edge-TTS (ពិសិដ្ឋ/ស្រីម៉ុម) ទៅជា WAV Stereo 44.1kHz សម្រាប់ Smart Timing Sync
  Future<bool> _convertEdgeMp3ToStereo44kWav({
    required String inputMp3Path,
    required String outputWavPath,
  }) async {
    final String cmd =
        '-y -i ${_q(inputMp3Path)} '
        '-af ${_q('aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo')} '
        '-c:a pcm_s16le ${_q(outputWavPath)}';
    final bool ok = await _runFfmpeg(cmd);
    return ok && await File(outputWavPath).exists();
  }

  /// បម្លែងអត្ថបទខ្មែរទៅជា File សំឡេងបម្រុង Offline ប្រើ `mms-tts` (`Sherpa-ONNX` ឬ System `flutter_tts`)
  Future<bool> _synthesizeOfflineMaleSpeech({
    required String text,
    required String outputPath,
    sherpa_onnx.OfflineTts? sherpaTts,
  }) async {
    if (sherpaTts != null) {
      final sherpa_onnx.GeneratedAudio audio = sherpaTts.generate(
        text: text,
        sid: 0,
        speed: 1.0,
      );
      if (audio.samples.isEmpty) return false;
      final bool saved = sherpa_onnx.writeWave(
        filename: outputPath,
        samples: audio.samples,
        sampleRate: audio.sampleRate,
      );
      if (!saved) return false;
      final File file = File(outputPath);
      return await file.exists() && await file.length() > 100;
    }

    final dynamic result = await _flutterTts.synthesizeToFile(
      text,
      outputPath,
      true,
    );
    if (result != 1) return false;

    final File file = File(outputPath);
    if (!await file.exists()) return false;
    return await file.length() > 100;
  }

  /// ដក ១ Frame JPEG កណ្ដាលឃ្លាពី Chunk វីដេអូសម្រាប់ Scan មុខតួអង្គប្រុស/ស្រី
  Future<bool> _extractVideoFrameForFaceScan({
    required String chunkVideoPath,
    required double timestampSec,
    required String outputJpegPath,
  }) async {
    final String cmd =
        '-y -ss ${timestampSec.toStringAsFixed(2)} -i ${_q(chunkVideoPath)} '
        '-frames:v 1 -vf scale=640:-2 -q:v 4 ${_q(outputJpegPath)}';
    final bool ok = await _runFfmpeg(cmd);
    return ok && await File(outputJpegPath).exists();
  }

  /// អនុវត្ត Filter DSP របស់តួអង្គនីមួយៗពី [VoiceProfile.buildFfmpegFilter]
  Future<bool> _applyCharacterVoiceDsp({
    required String inputPath,
    required String outputPath,
    required VoiceProfile profile,
  }) async {
    final String filter = profile.buildFfmpegFilter();
    final String cmd =
        '-y -i ${_q(inputPath)} -af ${_q(filter)} -c:a pcm_s16le ${_q(outputPath)}';
    return _runFfmpeg(cmd);
  }

  // ========================================================================
  // ផ្នែកដំណាក់កាលទី ៥៖ តម្រឹមម៉ោង Smart Sync, លាយសំឡេង និងតភ្ជាប់វីដេអូ
  // ========================================================================

  /// តម្រឹមប្រវែងសំឡេងខ្មែរឱ្យសមនឹងប្រឡោះពេលចិន (`end - start`)៖
  /// - បើវែងជាង៖ ប្រើ `atempo` បង្កើនល្បឿន (អតិបរមា 1.35x)
  /// - បើនៅតែប៉ះប្រយោគបន្ទាប់៖ ប្រើ `atrim` + `afade` កាត់ចុងថ្នមៗកុំឱ្យសំឡេងជាន់គ្នា
  Future<double> _applySmartTimingSync({
    required String dspWavPath,
    required String outputSyncedPath,
    required int slotStartMs,
    required int slotEndMs,
    required int nextSlotStartMs,
  }) async {
    final double actualDurationSec = await _probeAudioDurationSec(dspWavPath);
    final double slotDurationSec =
        ((slotEndMs - slotStartMs).clamp(150, 120000)) / 1000.0;

    double speedRatio = 1.0;
    if (actualDurationSec > slotDurationSec && slotDurationSec > 0.15) {
      speedRatio = (actualDurationSec / slotDurationSec)
          .clamp(1.0, maxSmartSyncAtempo);
    }

    final double projectedSec = actualDurationSec / speedRatio;
    final double maxNonOverlappingSec =
        ((nextSlotStartMs - slotStartMs - overlapGuardBufferMs)
                .clamp(200, 120000)) /
            1000.0;

    final List<String> filters = <String>[];
    if (speedRatio > 1.01) {
      filters.add('atempo=${speedRatio.toStringAsFixed(4)}');
    }

    if (projectedSec > maxNonOverlappingSec && maxNonOverlappingSec > 0.20) {
      final double fadeStart = (maxNonOverlappingSec - 0.04).clamp(0.05, 120.0);
      filters.add(
        'atrim=0:${maxNonOverlappingSec.toStringAsFixed(3)},'
        'afade=t=out:st=${fadeStart.toStringAsFixed(3)}:d=0.04',
      );
    }

    if (filters.isEmpty) {
      await File(dspWavPath).copy(outputSyncedPath);
      return 1.0;
    }

    filters.add(
      'aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo',
    );
    final String cmd =
        '-y -i ${_q(dspWavPath)} -af ${_q(filters.join(','))} -c:a pcm_s16le ${_q(outputSyncedPath)}';
    final bool ok = await _runFfmpeg(cmd);
    if (!ok) {
      await File(dspWavPath).copy(outputSyncedPath);
      return 1.0;
    }
    return speedRatio;
  }

  /// បង្កើត Audio Track សម្រាប់កំណាត់ ២ នាទី (រួមបញ្ចូលសំឡេងខ្មែរ + ភ្លេង Background បើមាន)
  Future<void> _buildChunkDubbedAudioTrack({
    required List<_PreparedDubClip> clips,
    required String? backgroundBedPath,
    required int chunkDurationMs,
    required Directory workDir,
    required String outputAudioPath,
  }) async {
    final double chunkSec = chunkDurationMs / 1000.0;

    String? voiceTrackPath;
    if (clips.isNotEmpty) {
      voiceTrackPath = await _mixPositionedClipsInBatches(
        clips: clips,
        workDir: workDir,
      );
    }

    // ករណីទី ១៖ មានទាំងសំឡេងខ្មែរ និងភ្លេង Background -> លាយបញ្ចូលគ្នា + ការពារកុំឱ្យបែកសំឡេង (`alimiter`)
    if (voiceTrackPath != null && backgroundBedPath != null) {
      final String cmd =
          '-y -i ${_q(backgroundBedPath)} -i ${_q(voiceTrackPath)} '
          '-filter_complex ${_q('[0:a]aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo[bg];'
              '[1:a]aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo,apad[vx];'
              '[bg][vx]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.95,'
              'atrim=0:${chunkSec.toStringAsFixed(3)}[out]')} '
          '-map "[out]" -c:a aac -b:a 192k ${_q(outputAudioPath)}';
      final bool ok = await _runFfmpeg(cmd);
      if (!ok) {
        throw StateError('Failed to mix Khmer voice track with background bed.');
      }
      return;
    }

    // ករណីទី ២៖ Replace Full Audio (មានតែសំឡេងខ្មែរសុទ្ធ)
    if (voiceTrackPath != null) {
      final String cmd =
          '-y -i ${_q(voiceTrackPath)} '
          '-af ${_q('apad,atrim=0:${chunkSec.toStringAsFixed(3)},alimiter=limit=0.95')} '
          '-c:a aac -b:a 192k ${_q(outputAudioPath)}';
      final bool ok = await _runFfmpeg(cmd);
      if (!ok) {
        throw StateError('Failed to encode Khmer voice track.');
      }
      return;
    }

    // ករណីទី ៣៖ គ្មានសំឡេងនិយាយក្នុង Chunk នេះ ប៉ុន្តែរក្សាភ្លេង Background
    if (backgroundBedPath != null) {
      final String cmd =
          '-y -i ${_q(backgroundBedPath)} -c:a aac -b:a 192k ${_q(outputAudioPath)}';
      final bool ok = await _runFfmpeg(cmd);
      if (!ok) {
        throw StateError('Failed to encode background audio track.');
      }
      return;
    }

    // ករណីទី ៤៖ Chunk ស្ងាត់សុទ្ធ -> បង្កើតសំឡេងស្ងាត់ (anullsrc) ដើម្បីកុំឱ្យខូចពេលតភ្ជាប់ Chunk
    final String silenceCmd =
        '-y -f lavfi -i anullsrc=channel_layout=stereo:sample_rate=44100 '
        '-t ${chunkSec.toStringAsFixed(3)} -c:a aac -b:a 128k ${_q(outputAudioPath)}';
    final bool ok = await _runFfmpeg(silenceCmd);
    if (!ok) {
      throw StateError('Failed to generate silent audio track for chunk.');
    }
  }

  /// ដាក់សំឡេងខ្មែរចូលចំម៉ោងដោយ `adelay` និងលាយជាក្រុមៗ (Batch 20 File) ជាមួយ `normalize=0`
  /// (ចំណាំ៖ `normalize=0` សំខាន់ណាស់ ដើម្បីកុំឱ្យ FFmpeg ចែកកម្រិតសំឡេងឱ្យខ្សោយពេលបញ្ចូលឃ្លាច្រើន)
  Future<String> _mixPositionedClipsInBatches({
    required List<_PreparedDubClip> clips,
    required Directory workDir,
  }) async {
    final List<String> batchOutputs = <String>[];

    for (int offset = 0; offset < clips.length; offset += amixBatchSize) {
      final int end = (offset + amixBatchSize).clamp(0, clips.length);
      final List<_PreparedDubClip> slice = clips.sublist(offset, end);
      final String batchOut = p.join(workDir.path, 'voice_batch_$offset.wav');

      final StringBuffer inputs = StringBuffer();
      final StringBuffer filter = StringBuffer();
      final StringBuffer mixLabels = StringBuffer();

      for (int j = 0; j < slice.length; j++) {
        final _PreparedDubClip clip = slice[j];
        inputs.write('-i ${_q(clip.audioPath)} ');
        filter.write(
          '[$j:a]aformat=sample_fmts=fltp:sample_rates=44100:channel_layouts=stereo,'
          'adelay=${clip.startMs}|${clip.startMs}[a$j];',
        );
        mixLabels.write('[a$j]');
      }

      if (slice.length == 1) {
        filter.write('[a0]anull[out]');
      } else {
        filter.write(
          '${mixLabels}amix=inputs=${slice.length}:duration=longest:normalize=0[out]',
        );
      }

      final String cmd =
          '-y ${inputs.toString()}-filter_complex ${_q(filter.toString())} '
          '-map "[out]" -c:a pcm_s16le ${_q(batchOut)}';
      final bool ok = await _runFfmpeg(cmd);
      if (!ok) {
        throw StateError('FFmpeg adelay/amix failed on voice batch $offset.');
      }
      batchOutputs.add(batchOut);
    }

    if (batchOutputs.length == 1) {
      return batchOutputs.first;
    }

    // លាយ Batch ទាំងអស់ចូលគ្នាជា Track សំឡេងខ្មែរតែមួយ
    final String mergedVoicePath = p.join(workDir.path, 'voice_merged_all.wav');
    final StringBuffer inputs = StringBuffer();
    final StringBuffer labels = StringBuffer();
    for (int b = 0; b < batchOutputs.length; b++) {
      inputs.write('-i ${_q(batchOutputs[b])} ');
      labels.write('[$b:a]');
    }

    final String cmd =
        '-y ${inputs.toString()}-filter_complex '
        '${_q('${labels}amix=inputs=${batchOutputs.length}:duration=longest:normalize=0[out]')} '
        '-map "[out]" -c:a pcm_s16le ${_q(mergedVoicePath)}';
    final bool ok = await _runFfmpeg(cmd);
    if (!ok) {
      throw StateError('FFmpeg failed merging voice batches.');
    }
    return mergedVoicePath;
  }

  /// បញ្ចូល Audio Track ខ្មែរជំនួស Audio ដើមក្នុង Chunk វីដេអូ ២ នាទី (ដោយរក្សារូបភាពដើម `-c:v copy`)
  Future<void> _muxAudioIntoChunkVideo({
    required String chunkVideoPath,
    required String dubbedAudioPath,
    required String outputChunkPath,
  }) async {
    final String cmd =
        '-y -i ${_q(chunkVideoPath)} -i ${_q(dubbedAudioPath)} '
        '-c:v copy -c:a aac -b:a 192k -map 0:v:0 -map 1:a:0 -shortest '
        '${_q(outputChunkPath)}';
    final bool ok = await _runFfmpeg(cmd);
    if (!ok) {
      throw StateError('Failed to merge dubbed audio into chunk video.');
    }
  }

  /// តភ្ជាប់ Chunk ទាំងអស់ដោយ FFmpeg Concat Demuxer (`-c copy` + `-movflags +faststart`)
  Future<void> _concatenateDubbedChunks({
    required List<String> dubbedChunkPaths,
    required String concatListPath,
    required String outputVideoPath,
  }) async {
    if (dubbedChunkPaths.length == 1) {
      await File(dubbedChunkPaths.first).copy(outputVideoPath);
      return;
    }

    final String listBody = dubbedChunkPaths
        .map((String path) => "file '${path.replaceAll("'", "'\\''")}'")
        .join('\n');
    await File(concatListPath).writeAsString(listBody);

    final String cmd =
        '-y -f concat -safe 0 -i ${_q(concatListPath)} '
        '-c copy -movflags +faststart ${_q(outputVideoPath)}';
    final bool ok = await _runFfmpeg(cmd);
    if (!ok) {
      throw StateError('Failed to concatenate dubbed chunks into final MP4.');
    }
  }

  // ========================================================================
  // អនុគមន៍ជំនួយទូទៅ (Probe, FFmpeg Execute, Cancel Check, Delete Cleanup)
  // ========================================================================

  Future<double> _probeAudioDurationSec(String audioPath) async {
    final session = await FFprobeKit.getMediaInformation(audioPath);
    final MediaInformation? info = await session.getMediaInformation();
    return double.tryParse(info?.getDuration() ?? '') ?? 0.0;
  }

  Future<bool> _runFfmpeg(String command) async {
    _throwIfCancelled();
    final session = await FFmpegKit.execute(command);
    final returnCode = await session.getReturnCode();
    return ReturnCode.isSuccess(returnCode);
  }

  /// ដាក់សញ្ញាធ្មេញកណ្តុរ "..." ជុំវិញ File Path ការពារករណីឈ្មោះ Folder មានដកឃ្លា
  String _q(String value) {
    final String escaped = value.replaceAll('"', '\\"');
    return '"$escaped"';
  }

  void _throwIfCancelled() {
    if (_isCancelled) {
      throw const DubbingCancelledException();
    }
  }

  Future<void> _safeDeleteFile(String path) async {
    try {
      final File file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Future<void> _safeDeleteDir(Directory dir) async {
    try {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
  }

  Future<void> _clearDirectoryContents(Directory dir) async {
    if (!await dir.exists()) return;
    for (final FileSystemEntity entity in dir.listSync()) {
      try {
        await entity.delete(recursive: true);
      } catch (_) {}
    }
  }
}

/// Exception ពិសេសសម្រាប់ផ្ដាច់ Pipeline ដោយសុវត្ថិភាពពេលអ្នកប្រើប្រាស់ចុច Cancel
class DubbingCancelledException implements Exception {
  const DubbingCancelledException();

  @override
  String toString() => 'Dubbing cancelled by user.';
}
