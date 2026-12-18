import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:video_player/video_player.dart';

import '../models/dubbing_models.dart';
import '../models/voice_profile.dart';
import '../services/app_update_service.dart';
import '../services/offline_pipeline_service.dart';

/// អេក្រង់មេរបស់ AngkorDub Mobile (Dark Mode UI)
///
/// គ្រប់គ្រង៖
/// 1. ការពិនិត្យ/ទាញយក Model Offline ពេលបើកកម្មវិធីដំបូង
/// 2. ការជ្រើសរើសវីដេអូ (MP4/MOV/MKV) និងពិនិត្យប្រវែង/ចំនួន Chunk ២ នាទី
/// 3. ការជ្រើសរើសសំឡេងតួអង្គខ្មែរ ៦ ប្រភេទ
/// 4. ប៊ូតុងប្ដូររវាងកាត់សំឡេងចិនចេញ (រក្សាភ្លេង) vs ជំនួសសំឡេងទាំងស្រុង
/// 5. របារវឌ្ឍនភាព Real-time (Chunk 2/5...) និងតារាង Live Subtitle ចិន ➔ ខ្មែរ
/// 6. កម្មវិធីចាក់វីដេអូសាកល្បង និងប៊ូតុងរក្សាទុកចូល Gallery/Photos
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  // ក្ដារពណ៌ Dark Mode តាមការរចនារបស់ AngkorDub Mobile
  static const Color _bgDark = Color(0xFF15161F);
  static const Color _cardDark = Color(0xFF1D1F2E);
  static const Color _borderDark = Color(0xFF2B2E43);
  static const Color _purple = Color(0xFF8C52FF);
  static const Color _green = Color(0xFF00E676);
  static const Color _textSecondary = Color(0xFF94A3B8);

  // ម៉ាស៊ីន Offline Pipeline ៥ ដំណាក់កាល និង Controller សម្រាប់អូសបញ្ជី Subtitle
  final OfflinePipelineService _pipeline = OfflinePipelineService();
  final ScrollController _subtitleScrollController = ScrollController();

  // ស្ថានភាព Model Offline (NLLB-200 ចិន➔ខ្មែរ + Sherpa-ONNX TTS ខ្មែរ)
  OfflineModelsStatus? _modelsStatus;
  bool _isCheckingModels = false;
  String? _modelStatusMessage;
  double? _modelDownloadProgress;

  // ព័ត៌មានវីដេអូដែលអ្នកប្រើប្រាស់បានជ្រើសរើស
  String? _selectedVideoPath;
  VideoProbeInfo? _selectedVideoInfo;
  bool _isProbingVideo = false;

  // ការកំណត់បញ្ចូលសំឡេង (Online Piseth/Sreymom + Auto Scan Face+Voice + Fallback ប្រុស #06 + រក្សាភ្លេង 80%)
  bool _autoDetectVoice = true;
  bool _enableFaceScan = true;
  bool _useOnlineEdgeTts = true;
  int _edgeTtsRatePercent = 0;
  VoiceProfile _selectedVoice = VoiceProfile.male;
  bool _removeOriginalVocals = true;

  // ស្ថានភាពទំហំ Model និងពិនិត្យ Update Version ក្នុងផ្ទាំង Settings
  double _downloadedModelsMb = 0.0;
  bool _isCheckingUpdate = false;
  AppUpdateInfo? _updateInfo;

  // ស្ថានភាពដំណើរការបច្ចុប្បន្ន
  bool _isProcessing = false;
  PipelineProgress? _progress;
  final List<SubtitleEntry> _liveSubtitles = <SubtitleEntry>[];
  String? _errorMessage;

  // លទ្ធផលវីដេអូចុងក្រោយ, VideoPlayer សម្រាប់មើលសាកល្បង និងការរក្សាទុក Gallery
  DubbingResult? _dubbingResult;
  VideoPlayerController? _videoController;
  bool _isExporting = false;
  bool _exportedToGallery = false;

  @override
  void initState() {
    super.initState();
    // ពេលបើកអេក្រង់ភ្លាម ពិនិត្យកញ្ចប់បកប្រែ Offline និង Khmer TTS ដោយស្វ័យប្រវត្តិ
    _initOfflineModelsOnLaunch();
  }

  @override
  void dispose() {
    _videoController?.dispose();
    _subtitleScrollController.dispose();
    super.dispose();
  }

  /// ពិនិត្យ និងទាញយក Model បកប្រែផ្ទាល់ចិន➔ខ្មែរ (NLLB-200 ONNX) តាម 4G/5G ឬ Wi-Fi ពេលបើកកម្មវិធី
  Future<void> _initOfflineModelsOnLaunch() async {
    setState(() {
      _isCheckingModels = true;
      _modelDownloadProgress = null;
      _modelStatusMessage = 'Checking direct NLLB-200 (zh→km) offline models...';
    });

    try {
      OfflineModelsStatus status = await _pipeline.checkOfflineModelsStatus();
      if (!status.translationPacksReady) {
        status = await _pipeline.ensureOfflineTranslationModels(
          onStatus: (String msg, double? progress) {
            if (mounted) {
              setState(() {
                _modelStatusMessage = msg;
                _modelDownloadProgress = progress;
              });
            }
          },
        );
      }

      final double modelsMb = await _pipeline.getDownloadedModelsSizeMb();
      final String ttsLabel = status.sherpaKhmerTtsReady
          ? 'Piseth & Sreymom + Offline #06'
          : status.systemKhmerTtsReady
              ? 'Piseth & Sreymom + System TTS'
              : 'Tap Setup Packs';

      final String mtLabel = status.translationPacksReady
          ? 'All AI Packs Ready'
          : 'Tap Setup Packs to download';

      if (!mounted) return;
      setState(() {
        _modelsStatus = status;
        _downloadedModelsMb = modelsMb;
        _modelDownloadProgress = null;
        _modelStatusMessage = status.khmerTtsAvailable
            ? '$mtLabel • $ttsLabel'
            : '$mtLabel • Bundle Khmer ONNX TTS or install km-KH voice';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _modelStatusMessage =
            'Download paused/failed ($e). Tap Setup Packs to retry (4G/Wi-Fi).';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isCheckingModels = false;
          _modelDownloadProgress = null;
        });
      }
    }
  }

  /// ជ្រើសរើសវីដេអូដោយផ្ទាល់ពីកម្មវិធី Photos លើ iPhone / Android Gallery
  Future<void> _pickVideoFromPhotos() async {
    if (_isProcessing || _isProbingVideo) return;

    final ImagePicker picker = ImagePicker();
    final XFile? picked = await picker.pickVideo(source: ImageSource.gallery);
    if (picked == null) return;
    await _loadSelectedVideo(picked.path);
  }

  /// ជ្រើសរើសវីដេអូ (.mp4, .mov, .mkv) ពីកម្មវិធី Files / iCloud Drive
  Future<void> _pickVideoFromFiles() async {
    if (_isProcessing || _isProbingVideo) return;

    final PlatformFile? picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const <String>['mp4', 'mov', 'mkv'],
    );

    if (picked == null || picked.path == null) return;
    await _loadSelectedVideo(picked.path!);
  }

  /// ផ្ទុកឯកសារវីដេអូដែលបានជ្រើស ហើយប្រើ FFprobe ពិនិត្យប្រវែង និងព័ត៌មាន Stream
  Future<void> _loadSelectedVideo(String path) async {

    setState(() {
      _isProbingVideo = true;
      _errorMessage = null;
      _dubbingResult = null;
      _exportedToGallery = false;
      _liveSubtitles.clear();
    });

    await _disposeVideoPreview();

    try {
      final VideoProbeInfo info = await _pipeline.probeVideoInfo(path);
      if (info.duration <= Duration.zero) {
        throw StateError('Selected video appears empty or corrupted.');
      }
      if (!mounted) return;
      setState(() {
        _selectedVideoPath = path;
        _selectedVideoInfo = info;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _selectedVideoPath = null;
        _selectedVideoInfo = null;
        _errorMessage = 'Could not read video metadata: $e';
      });
    } finally {
      if (mounted) {
        setState(() => _isProbingVideo = false);
      }
    }
  }

  /// ចាប់ផ្ដើមដំណើរការបញ្ចូលសំឡេង ៥ ដំណាក់កាល និងទទួល Progress Real-time មកបង្ហាញលើ UI
  Future<void> _startDubbing() async {
    if (_selectedVideoPath == null || _isProcessing) return;

    await _disposeVideoPreview();

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
      _dubbingResult = null;
      _exportedToGallery = false;
      _liveSubtitles.clear();
      _progress = const PipelineProgress(
        stage: PipelineStage.preparingModels,
        overallProgress: 0.01,
        currentChunk: 0,
        totalChunks: 0,
        statusMessage: 'Initializing 5-stage Chinese → Khmer dubbing engine...',
      );
    });

    try {
      final DubbingResult result = await _pipeline.processVideo(
        inputVideoPath: _selectedVideoPath!,
        voiceProfile: _selectedVoice,
        removeOriginalVocals: _removeOriginalVocals,
        autoDetectVoice: _autoDetectVoice,
        enableFaceScan: _enableFaceScan,
        useOnlineEdgeTts: _useOnlineEdgeTts,
        edgeTtsRatePercent: _edgeTtsRatePercent,
        onProgress: (PipelineProgress p) {
          if (!mounted) return;
          setState(() {
            _progress = p;
            // បន្ថែម Subtitle ថ្មីចូលតារាង Live Log ហើយអូសចុះក្រោមដោយស្វ័យប្រវត្តិ
            if (p.latestSubtitle != null) {
              _liveSubtitles.add(p.latestSubtitle!);
              _scrollSubtitlesToBottom();
            }
          });
        },
      );

      if (!mounted) return;
      await _initializeVideoPreview(result.outputVideoPath);

      setState(() {
        _dubbingResult = result;
        _isProcessing = false;
      });
    } on DubbingCancelledException {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _progress = const PipelineProgress(
          stage: PipelineStage.cancelled,
          overallProgress: 0,
          currentChunk: 0,
          totalChunks: 0,
          statusMessage: 'Dubbing cancelled and temporary cache cleared.',
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = e.toString();
        _progress = PipelineProgress(
          stage: PipelineStage.failed,
          overallProgress: _progress?.overallProgress ?? 0,
          currentChunk: _progress?.currentChunk ?? 0,
          totalChunks: _progress?.totalChunks ?? 0,
          statusMessage: 'Pipeline stopped due to an error.',
        );
      });
    }
  }

  /// បញ្ឈប់ដំណើរការកណ្ដាលទី និងលុប Cache
  Future<void> _cancelDubbing() async {
    await _pipeline.cancel();
  }

  /// បើក VideoPlayerController ដើម្បីចាក់មើលវីដេអូខ្មែរដែលទើបបញ្ចូលសំឡេងរួច
  Future<void> _initializeVideoPreview(String outputPath) async {
    final VideoPlayerController controller =
        VideoPlayerController.file(File(outputPath));
    await controller.initialize();
    controller.addListener(() {
      if (mounted) setState(() {});
    });
    if (!mounted) {
      await controller.dispose();
      return;
    }
    setState(() {
      _videoController = controller;
    });
  }

  Future<void> _disposeVideoPreview() async {
    final VideoPlayerController? prev = _videoController;
    _videoController = null;
    if (prev != null) {
      await prev.dispose();
    }
  }

  /// ស្នើសុំសិទ្ធិ និងរក្សាទុកវីដេអូបញ្ចូលសំឡេងរួចចូល Gallery/Photos (Album: AngkorDub)
  Future<void> _exportToGallery() async {
    final DubbingResult? result = _dubbingResult;
    if (result == null || _isExporting) return;

    setState(() => _isExporting = true);
    try {
      if (Platform.isAndroid) {
        await Permission.videos.request();
        await Permission.storage.request();
      } else if (Platform.isIOS) {
        await Permission.photosAddOnly.request();
      }

      final bool hasAccess = await Gal.hasPermission(toAlbum: true);
      if (!hasAccess) {
        final bool granted = await Gal.requestPermission(toAlbum: true);
        if (!granted) {
          throw StateError('Gallery permission denied.');
        }
      }

      await Gal.putVideo(result.outputVideoPath, album: 'AngkorDub');
      if (!mounted) return;

      setState(() => _exportedToGallery = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: _green,
          content: Text(
            'Saved to Gallery (AngkorDub album)!',
            style: TextStyle(color: Colors.black, fontWeight: FontWeight.w600),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.redAccent,
          content: Text('Export failed: $e'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  void _scrollSubtitlesToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_subtitleScrollController.hasClients) {
        _subtitleScrollController.animateTo(
          _subtitleScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String _formatDuration(Duration d) {
    final int hours = d.inHours;
    final int minutes = d.inMinutes.remainder(60);
    final int seconds = d.inSeconds.remainder(60);
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:'
          '${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bgDark,
      appBar: AppBar(
        backgroundColor: _bgDark,
        elevation: 0,
        titleSpacing: 16,
        title: Row(
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: Image.asset(
                'assets/icon/app_icon.png',
                width: 38,
                height: 38,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 12),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'AngkorDub Mobile',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                Text(
                  'Piseth & Sreymom + Offline #06 • zh → km',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: _textSecondary,
                  ),
                ),
              ],
            ),
          ],
        ),
        // ស្លាកស្ថានភាព Offline និងប៊ូតុង Setting (Only Icon) ខាងស្ដាំ AppBar
        actions: <Widget>[
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: InkWell(
              onTap: _isCheckingModels ? null : _initOfflineModelsOnLaunch,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _cardDark,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: (_modelsStatus?.translationPacksReady ?? false)
                        ? _green.withOpacity(0.55)
                        : _purple.withOpacity(0.55),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      _isCheckingModels
                          ? Icons.downloading_rounded
                          : Icons.offline_bolt_rounded,
                      size: 15,
                      color: (_modelsStatus?.translationPacksReady ?? false)
                          ? _green
                          : _purple,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      _isCheckingModels
                          ? 'Syncing'
                          : (_modelsStatus?.translationPacksReady ?? false)
                              ? 'Offline Ready'
                              : 'Setup Packs',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: _openSettingsSheet,
            icon: const Icon(
              Icons.settings_rounded,
              color: Colors.white70,
              size: 22,
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: <Widget>[
            if (_modelStatusMessage != null) _buildOfflineBanner(),
            const SizedBox(height: 12),
            _buildVideoPickerCard(),         // ផ្នែក ១៖ ជ្រើសរើសវីដេអូ & មើលប្រវែង
            const SizedBox(height: 16),
            _buildVoiceSelectorCard(),       // ផ្នែក ២៖ ជ្រើសសំឡេងតួអង្គ ៦ ប្រភេទ
            const SizedBox(height: 16),
            _buildVocalRemovalToggleCard(),  // ផ្នែក ៣៖ កុងតាក់ដកសំឡេងចិន / ជំនួសទាំងស្រុង
            const SizedBox(height: 18),
            _buildActionButton(),            // ប៊ូតុងចាប់ផ្ដើម ឬ បោះបង់
            if (_progress != null) ...<Widget>[
              const SizedBox(height: 16),
              _buildProgressCard(),          // របារវឌ្ឍនភាព Chunk តាមពេលជាក់ស្ដែង
            ],
            if (_errorMessage != null) ...<Widget>[
              const SizedBox(height: 14),
              _buildErrorCard(),             // បង្ហាញសារកំហុសបើមានបញ្ហា
            ],
            if (_liveSubtitles.isNotEmpty) ...<Widget>[
              const SizedBox(height: 16),
              _buildSubtitlePreviewCard(),   // តារាងអក្សររត់ ចិន ➔ ខ្មែរ Real-time
            ],
            if (_dubbingResult != null) ...<Widget>[
              const SizedBox(height: 16),
              _buildResultPreviewAndExportCard(), // ចាក់វីដេអូសាកល្បង និង Export ចូល Gallery
            ],
          ],
        ),
      ),
    );
  }

  /// ផ្ទាំងជូនដំណឹងខាងលើបង្ហាញស្ថានភាព Model Offline និងរបារវឌ្ឍនភាពពេលទាញយក
  Widget _buildOfflineBanner() {
    final bool ready = _modelsStatus?.translationPacksReady ?? false;
    final bool ttsOk = _modelsStatus?.khmerTtsAvailable ?? true;
    final Color statusColor = (ready && ttsOk) ? _green : Colors.amberAccent;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: statusColor.withOpacity(0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                ready ? Icons.verified_user_rounded : Icons.cloud_download_rounded,
                size: 18,
                color: statusColor,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _modelStatusMessage!,
                  style: const TextStyle(fontSize: 12.5, color: Colors.white70),
                ),
              ),
            ],
          ),
          if (_isCheckingModels && _modelDownloadProgress != null) ...<Widget>[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: _modelDownloadProgress!.clamp(0.0, 1.0),
                minHeight: 5,
                backgroundColor: _borderDark,
                valueColor: const AlwaysStoppedAnimation<Color>(_purple),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// កាតជ្រើសរើសវីដេអូប្រភព និងបង្ហាញប្រវែង + ចំនួនកំណាត់ ២ នាទី
  Widget _buildVideoPickerCard() {
    final VideoProbeInfo? info = _selectedVideoInfo;
    final String? path = _selectedVideoPath;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                const Text(
                  '1. Source Video (Chinese)',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                if (info != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: _purple.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${info.estimatedChunkCount} × 2m chunks',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _purple,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: (_isProcessing || _isProbingVideo)
                  ? null
                  : _pickVideoFromPhotos,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: _bgDark,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: path != null ? _green.withOpacity(0.6) : _borderDark,
                  ),
                ),
                child: _isProbingVideo
                    ? const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: _purple,
                            ),
                          ),
                          SizedBox(width: 12),
                          Text('Inspecting video streams & duration...'),
                        ],
                      )
                    : path == null || info == null
                        ? const Column(
                            children: <Widget>[
                              Icon(
                                Icons.video_file_rounded,
                                size: 36,
                                color: _purple,
                              ),
                              SizedBox(height: 8),
                              Text(
                                'Pick video from iPhone Photos or Files',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'Supports MP4, MOV, MKV • OOM-safe 2-min chunking',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: _textSecondary,
                                ),
                              ),
                            ],
                          )
                        : Row(
                            children: <Widget>[
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: _green.withOpacity(0.14),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Icon(
                                  Icons.movie_creation_rounded,
                                  color: _green,
                                  size: 26,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      p.basename(path),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Duration: ${_formatDuration(info.duration)} • '
                                      '${info.width}×${info.height} • '
                                      '${info.hasAudio ? "${info.audioChannels}ch audio" : "No audio"}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: _textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(
                                Icons.check_circle_rounded,
                                color: _green,
                              ),
                            ],
                          ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: (_isProcessing || _isProbingVideo)
                        ? null
                        : _pickVideoFromPhotos,
                    icon: const Icon(Icons.photo_library_rounded, size: 18),
                    label: const Text('From Photos'),
                    style: FilledButton.styleFrom(
                      backgroundColor: _purple.withOpacity(0.18),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: _purple.withOpacity(0.45)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: (_isProcessing || _isProbingVideo)
                        ? null
                        : _pickVideoFromFiles,
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: const Text('From Files'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white70,
                      side: const BorderSide(color: _borderDark),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// កាត Grid ២ ជួរសម្រាប់ជ្រើសរើសសំឡេងតួអង្គខ្មែរទាំង ៦ ប្រភេទ + កុងតាក់ Auto Voice
  Widget _buildVoiceSelectorCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              '2. Khmer Character Voice Profile',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(
                color: _bgDark,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _autoDetectVoice
                      ? _green.withOpacity(0.55)
                      : _borderDark,
                ),
              ),
              child: SwitchListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                activeColor: _green,
                activeTrackColor: _green.withOpacity(0.32),
                value: _autoDetectVoice,
                onChanged: _isProcessing
                    ? null
                    : (bool val) => setState(() => _autoDetectVoice = val),
                title: const Text(
                  'Auto Match (Scan មុខ + សំឡេង)',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                subtitle: Text(
                  _autoDetectVoice
                      ? (_enableFaceScan
                          ? 'Scan មុខប្រុស/ស្រី + សំឡេងដើមឱ្យត្រូវតាមសាច់រឿង'
                          : 'វិភាគសំឡេងដើម (Audio Pitch) ប្រុស ឬ ស្រី ស្វ័យប្រវត្តិ')
                      : 'ប្រើសំឡេងតែ ១ ប្រភេទខាងក្រោមសម្រាប់វីដេអូទាំងមូល',
                  style: const TextStyle(fontSize: 11.5, color: _textSecondary),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              _autoDetectVoice
                  ? 'Fallback voice if line is too short/noisy:'
                  : 'Select fixed voice profile:',
              style: const TextStyle(fontSize: 12, color: _textSecondary),
            ),
            const SizedBox(height: 10),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: VoiceProfile.presets.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.55,
              ),
              itemBuilder: (BuildContext context, int index) {
                final VoiceProfile profile = VoiceProfile.presets[index];
                final bool selected = profile.id == _selectedVoice.id;

                return InkWell(
                  onTap: _isProcessing
                      ? null
                      : () => setState(() => _selectedVoice = profile),
                  borderRadius: BorderRadius.circular(14),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: selected
                          ? _purple.withOpacity(0.16)
                          : _bgDark,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: selected ? _purple : _borderDark,
                        width: selected ? 1.8 : 1.0,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Icon(
                              profile.icon,
                              size: 20,
                              color: selected ? _green : profile.badgeColor,
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: profile.badgeColor.withOpacity(0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${profile.pitchLabel} • ${profile.speedLabel}',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: profile.badgeColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              profile.khmerName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              profile.englishName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: _textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  /// ប្រអប់ Tick ប្ដូររវាងកាត់សំឡេងចិន (រក្សាភ្លេង BGM 80%) និងលុបទាំងអស់ (សល់តែសំឡេងខ្មែរ)
  Widget _buildVocalRemovalToggleCard() {
    return Card(
      child: CheckboxListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        controlAffinity: ListTileControlAffinity.leading,
        activeColor: _green,
        checkColor: Colors.black,
        value: _removeOriginalVocals,
        onChanged: _isProcessing
            ? null
            : (bool? val) {
                if (val != null) {
                  setState(() => _removeOriginalVocals = val);
                }
              },
        title: const Text(
          'រក្សាភ្លេង Background 80% (ដកសំឡេងចិន)',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        subtitle: Text(
          _removeOriginalVocals
              ? 'Ticked: លុបសំឡេងនិយាយចិន តែរក្សាភ្លេង BGM ត្រឹម 80%'
              : 'Unticked: លុបទាំងសំឡេងចិន និងភ្លេង BGM (សល់តែសំឡេងខ្មែរ)',
          style: const TextStyle(fontSize: 12, color: _textSecondary),
        ),
      ),
    );
  }

  /// ប៊ូតុងចាប់ផ្ដើមបញ្ចូលសំឡេង ឬ ប៊ូតុងបោះបង់ពេលកំពុងដំណើរការ
  Widget _buildActionButton() {
    final bool canStart = _selectedVideoPath != null && !_isProbingVideo;

    if (_isProcessing) {
      return SizedBox(
        height: 54,
        child: OutlinedButton.icon(
          onPressed: _cancelDubbing,
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.redAccent,
            side: const BorderSide(color: Colors.redAccent),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          icon: const Icon(Icons.stop_circle_outlined),
          label: const Text(
            'Cancel Dubbing & Clear Cache',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ),
      );
    }

    return SizedBox(
      height: 56,
      child: ElevatedButton.icon(
        onPressed: canStart ? _startDubbing : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: _purple,
          disabledBackgroundColor: _borderDark,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          elevation: 0,
        ),
        icon: const Icon(Icons.auto_awesome_rounded),
        label: const Text(
          'Start Offline Khmer Dubbing',
          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  /// កាតរបារវឌ្ឍនភាពបង្ហាញលេខ Chunk (ឧ. Chunk 2/5) និងដំណាក់កាលបច្ចុប្បន្ន
  Widget _buildProgressCard() {
    final PipelineProgress progress = _progress!;
    final int pct = (progress.overallProgress * 100).round().clamp(0, 100);
    final String chunkBadge = progress.totalChunks > 0
        ? 'Chunk ${progress.currentChunk}/${progress.totalChunks}'
        : 'Preparing';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _purple.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    chunkBadge,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _purple,
                    ),
                  ),
                ),
                Text(
                  '$pct%',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: _green,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: progress.overallProgress,
                minHeight: 8,
                backgroundColor: _bgDark,
                valueColor: AlwaysStoppedAnimation<Color>(
                  progress.stage == PipelineStage.completed ? _green : _purple,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              progress.stage.displayLabel,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              progress.statusMessage,
              style: const TextStyle(fontSize: 12, color: _textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.redAccent.withOpacity(0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.redAccent.withOpacity(0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(Icons.error_outline_rounded, color: Colors.redAccent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _errorMessage!,
              style: const TextStyle(fontSize: 12.5, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  /// កាតបង្ហាញអត្ថបទ ចិន ➔ ខ្មែរ ដែលបកប្រែ និងបញ្ចូលសំឡេងរួចតាមលំដាប់ពេល
  Widget _buildSubtitlePreviewCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                const Text(
                  'Live Subtitle Log (Chinese → Khmer)',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                Text(
                  '${_liveSubtitles.length} lines',
                  style: const TextStyle(fontSize: 12, color: _green),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              height: 210,
              decoration: BoxDecoration(
                color: _bgDark,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _borderDark),
              ),
              child: ListView.separated(
                controller: _subtitleScrollController,
                padding: const EdgeInsets.all(10),
                itemCount: _liveSubtitles.length,
                separatorBuilder: (_, __) =>
                    const Divider(color: _borderDark, height: 14),
                itemBuilder: (BuildContext context, int idx) {
                  final SubtitleEntry item = _liveSubtitles[idx];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Text(
                            item.formattedTimeRange,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _purple,
                            ),
                          ),
                          if (item.voiceKhmerName != null) ...<Widget>[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: _purple.withOpacity(0.18),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                item.isAutoDetectedVoice
                                    ? 'Auto: ${item.voiceKhmerName}'
                                    : item.voiceKhmerName!,
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                          // បង្ហាញស្លាកល្បឿន Smart Sync បើប្រយោគខ្មែរត្រូវបានបង្កើនល្បឿន (រហូតដល់ 1.35x)
                          if (item.appliedSpeedRatio > 1.01) ...<Widget>[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: _green.withOpacity(0.14),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                'Sync ${item.appliedSpeedRatio.toStringAsFixed(2)}x',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: _green,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        item.chineseText,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: _textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        item.khmerText,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// កាតចាក់វីដេអូសាកល្បង (VideoPlayer) និងប៊ូតុងរក្សាទុកចូល Gallery
  Widget _buildResultPreviewAndExportCard() {
    final DubbingResult result = _dubbingResult!;
    final VideoPlayerController? vc = _videoController;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                const Text(
                  'Dubbed Video Preview',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                Text(
                  '${result.totalChunksProcessed} chunks • '
                  '${result.processingDuration.inSeconds}s',
                  style: const TextStyle(fontSize: 12, color: _green),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (vc != null && vc.value.isInitialized)
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  color: Colors.black,
                  child: Column(
                    children: <Widget>[
                      AspectRatio(
                        aspectRatio: vc.value.aspectRatio,
                        child: VideoPlayer(vc),
                      ),
                      Container(
                        color: _bgDark,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Row(
                          children: <Widget>[
                            IconButton(
                              onPressed: () {
                                vc.value.isPlaying ? vc.pause() : vc.play();
                              },
                              icon: Icon(
                                vc.value.isPlaying
                                    ? Icons.pause_circle_filled_rounded
                                    : Icons.play_circle_filled_rounded,
                                color: _purple,
                                size: 32,
                              ),
                            ),
                            Expanded(
                              child: VideoProgressIndicator(
                                vc,
                                allowScrubbing: true,
                                colors: const VideoProgressColors(
                                  playedColor: _purple,
                                  bufferedColor: _borderDark,
                                  backgroundColor: Colors.white12,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              '${_formatDuration(vc.value.position)} / '
                              '${_formatDuration(vc.value.duration)}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: _textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _isExporting ? null : _exportToGallery,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _exportedToGallery ? _cardDark : _green,
                  foregroundColor:
                      _exportedToGallery ? _green : Colors.black,
                  side: _exportedToGallery
                      ? const BorderSide(color: _green)
                      : BorderSide.none,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: _isExporting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.black,
                        ),
                      )
                    : Icon(
                        _exportedToGallery
                            ? Icons.check_circle_rounded
                            : Icons.save_alt_rounded,
                      ),
                label: Text(
                  _isExporting
                      ? 'Saving to Gallery...'
                      : _exportedToGallery
                          ? 'Saved to Gallery (AngkorDub)'
                          : 'Export & Save to Gallery',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// បើកផ្ទាំង Settings (Update Version, Face Scan, Offline AI Packs, Clear Cache)
  Future<void> _openSettingsSheet() async {
    final double currentMb = await _pipeline.getDownloadedModelsSizeMb();
    if (mounted) {
      setState(() => _downloadedModelsMb = currentMb);
    }
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _cardDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (BuildContext sheetContext) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setSheetState) {
            final OfflineModelsStatus? status = _modelsStatus;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: _borderDark,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          const Row(
                            children: <Widget>[
                              Icon(Icons.settings_rounded, color: _purple),
                              SizedBox(width: 8),
                              Text(
                                'Settings (ការកំណត់)',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: _purple.withOpacity(0.18),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text(
                              'v${AppUpdateService.currentVersion}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: _purple,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // ផ្នែក ១៖ ពិនិត្យ Update Version
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: _bgDark,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _borderDark),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              'App Version & Update',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _updateInfo?.summaryMessage ??
                                  'Installed: v${AppUpdateService.currentVersion} • Tap below to check GitHub for newer .ipa builds.',
                              style: const TextStyle(
                                fontSize: 12,
                                color: _textSecondary,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: FilledButton.tonalIcon(
                                    onPressed: _isCheckingUpdate
                                        ? null
                                        : () async {
                                            setSheetState(
                                              () => _isCheckingUpdate = true,
                                            );
                                            final AppUpdateInfo info =
                                                await AppUpdateService()
                                                    .checkForUpdate();
                                            if (!mounted) return;
                                            setState(() {
                                              _updateInfo = info;
                                              _isCheckingUpdate = false;
                                            });
                                            setSheetState(() {});
                                          },
                                    icon: _isCheckingUpdate
                                        ? const SizedBox(
                                            width: 15,
                                            height: 15,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.system_update_rounded,
                                            size: 18,
                                          ),
                                    label: Text(
                                      _isCheckingUpdate
                                          ? 'Checking...'
                                          : 'Check Update',
                                    ),
                                    style: FilledButton.styleFrom(
                                      backgroundColor:
                                          _purple.withOpacity(0.22),
                                      foregroundColor: Colors.white,
                                    ),
                                  ),
                                ),
                                if (_updateInfo != null) ...<Widget>[
                                  const SizedBox(width: 8),
                                  OutlinedButton.icon(
                                    onPressed: () async {
                                      await Clipboard.setData(
                                        ClipboardData(
                                          text: _updateInfo!.downloadPageUrl,
                                        ),
                                      );
                                      if (!ctx.mounted) return;
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Copied GitHub download link!',
                                          ),
                                        ),
                                      );
                                    },
                                    icon: const Icon(
                                      Icons.copy_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('Copy Link'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: _green,
                                      side: const BorderSide(color: _green),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: () async {
                                  await Clipboard.setData(
                                    const ClipboardData(
                                      text: AppUpdateService.sideStoreSourceUrl,
                                    ),
                                  );
                                  if (!ctx.mounted) return;
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Copied SideStore Source URL! Paste in SideStore ➔ Sources ➔ +',
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(
                                  Icons.add_to_home_screen_rounded,
                                  size: 16,
                                ),
                                label: const Text('Copy SideStore Source URL'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: _purple,
                                  side: const BorderSide(color: _purple),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // ផ្នែក ២៖ ការកំណត់សំឡេង ពិសិដ្ឋ/ស្រីម៉ុម, ល្បឿន, Scan មុខ និងភ្លេង BGM
                      Container(
                        decoration: BoxDecoration(
                          color: _bgDark,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _borderDark),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            SwitchListTile(
                              activeColor: _green,
                              value: _useOnlineEdgeTts,
                              onChanged: _isProcessing
                                  ? null
                                  : (bool v) {
                                      setState(() => _useOnlineEdgeTts = v);
                                      setSheetState(() {});
                                    },
                              title: const Text(
                                'សំឡេង ពិសិដ្ឋ & ស្រីម៉ុម (Online)',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                              subtitle: const Text(
                                'ប្រើ 4G/Wi-Fi ដោយគ្មាន API Key (បើគ្មានអ៊ីនធឺណិត ប្រើប្រុស #06)',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: _textSecondary,
                                ),
                              ),
                            ),
                            if (_useOnlineEdgeTts) ...<Widget>[
                              const Divider(height: 1, color: _borderDark),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  10,
                                  16,
                                  12,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    const Text(
                                      'ល្បឿននិយាយ (ពិសិដ្ឋ / ស្រីម៉ុម)',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: <int>[-10, 0, 10, 20]
                                          .map((int rate) {
                                        final bool isSelected =
                                            _edgeTtsRatePercent == rate;
                                        final String label = rate == 0
                                            ? '0% ធម្មតា'
                                            : rate > 0
                                                ? '+$rate%'
                                                : '$rate%';
                                        return ChoiceChip(
                                          label: Text(
                                            label,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: isSelected
                                                  ? Colors.black
                                                  : Colors.white70,
                                            ),
                                          ),
                                          selected: isSelected,
                                          selectedColor: _green,
                                          backgroundColor: _cardDark,
                                          side: BorderSide(
                                            color: isSelected
                                                ? _green
                                                : _borderDark,
                                          ),
                                          onSelected: _isProcessing
                                              ? null
                                              : (_) {
                                                  setState(
                                                    () => _edgeTtsRatePercent =
                                                        rate,
                                                  );
                                                  setSheetState(() {});
                                                },
                                        );
                                      }).toList(),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const Divider(height: 1, color: _borderDark),
                            SwitchListTile(
                              activeColor: _green,
                              value: _enableFaceScan,
                              onChanged: _isProcessing
                                  ? null
                                  : (bool v) {
                                      setState(() => _enableFaceScan = v);
                                      setSheetState(() {});
                                    },
                              title: const Text(
                                'Scan មុខតួអង្គ (Face + Gender AI)',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                              subtitle: const Text(
                                'ពិនិត្យមុខក្នុងវីដេអូផ្សំជាមួយសំឡេងដើមដើម្បីចាប់ភេទប្រុស/ស្រី',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: _textSecondary,
                                ),
                              ),
                            ),
                            const Divider(height: 1, color: _borderDark),
                            CheckboxListTile(
                              controlAffinity: ListTileControlAffinity.leading,
                              activeColor: _green,
                              checkColor: Colors.black,
                              value: _removeOriginalVocals,
                              onChanged: _isProcessing
                                  ? null
                                  : (bool? v) {
                                      if (v != null) {
                                        setState(
                                          () => _removeOriginalVocals = v,
                                        );
                                        setSheetState(() {});
                                      }
                                    },
                              title: const Text(
                                'រក្សាភ្លេង BGM 80% (ដកសំឡេងចិន)',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // ផ្នែក ៣៖ ស្ថានភាព Offline AI Packs & Storage
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: _bgDark,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: _borderDark),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                const Text(
                                  'Offline AI Models',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                Text(
                                  '${_downloadedModelsMb.toStringAsFixed(0)} MB cached',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: _textSecondary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            _buildModelStatusRow(
                              'NLLB-200 Direct (zh→km)',
                              status?.nllbTranslationReady ?? false,
                            ),
                            _buildModelStatusRow(
                              'Male #06 Fallback (MMS-TTS Sherpa)',
                              status?.sherpaKhmerTtsReady ?? false,
                            ),
                            _buildModelStatusRow(
                              'Face & Gender AI (det_10g + genderage)',
                              status?.faceGenderReady ?? false,
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: _isCheckingModels
                                        ? null
                                        : () {
                                            Navigator.of(sheetContext).pop();
                                            _initOfflineModelsOnLaunch();
                                          },
                                    icon: const Icon(
                                      Icons.download_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('Sync Packs'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: _purple,
                                      side: const BorderSide(color: _purple),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: _isProcessing
                                        ? null
                                        : () async {
                                            final int cleaned =
                                                await _pipeline
                                                    .clearTemporaryCache();
                                            if (!ctx.mounted) return;
                                            ScaffoldMessenger.of(ctx)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  'Cleared $cleaned temp job folder(s).',
                                                ),
                                              ),
                                            );
                                          },
                                    icon: const Icon(
                                      Icons.cleaning_services_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('Clear Cache'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white70,
                                      side: const BorderSide(
                                        color: _borderDark,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildModelStatusRow(String label, bool ready) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          Icon(
            ready ? Icons.check_circle_rounded : Icons.pending_rounded,
            size: 15,
            color: ready ? _green : Colors.amberAccent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }
}
