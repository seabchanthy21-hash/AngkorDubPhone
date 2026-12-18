import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'http_model_downloader.dart';

/// Tokenizer ពី `tts_meta.json` របស់ `sengtha/khmer-tts-female-v2`
class KhmerV2MetaTokenizer {
  KhmerV2MetaTokenizer._({
    required Map<String, int> charToId,
    required this.blankId,
    required this.addBlank,
    required this.sampleRate,
  }) : _charToId = charToId;

  factory KhmerV2MetaTokenizer.fromJsonMap(Map<String, dynamic> meta) {
    final List<dynamic> vocabList =
        (meta['vocab'] as List<dynamic>?) ?? const <dynamic>[];
    final Map<String, int> map = <String, int>{};
    for (int i = 0; i < vocabList.length; i++) {
      final String sym = vocabList[i].toString();
      map[sym] = i;
    }

    final String blankSymbol = (meta['blank'] as String?) ?? '@';
    final int blankId = map[blankSymbol] ?? 0;
    final bool addBlank = (meta['add_blank'] as bool?) ?? true;
    final int sampleRate = (meta['sample_rate'] as num?)?.toInt() ?? 22050;

    return KhmerV2MetaTokenizer._(
      charToId: map,
      blankId: blankId,
      addBlank: addBlank,
      sampleRate: sampleRate,
    );
  }

  final Map<String, int> _charToId;
  final int blankId;
  final bool addBlank;
  final int sampleRate;

  /// បម្លែងអក្សរខ្មែរទៅជា `[blank, id1, blank, id2, blank, ...]`
  /// — ត្រឡប់បញ្ជីទទេ ប្រសិនបើគ្មានតួអក្សរដែលស្គាល់ (ឧ. មានតែអក្សរអង់គ្លេស)
  List<int> encode(String text) {
    final List<int> rawIds = <int>[];
    for (final int rune in text.runes) {
      final String ch = String.fromCharCode(rune);
      final int? id = _charToId[ch];
      if (id != null && id != blankId) {
        rawIds.add(id);
      }
    }

    if (rawIds.isEmpty) return const <int>[];
    if (!addBlank) return rawIds;

    final List<int> interleaved = <int>[blankId];
    for (final int id in rawIds) {
      interleaved.add(id);
      interleaved.add(blankId);
    }
    return interleaved;
  }
}

/// ម៉ាស៊ីនសំឡេងស្រី Offline (`sengtha/khmer-tts-female-v2` — `khmer_tts_ls100.onnx`)
///
/// ប្រើ `flutter_onnxruntime` ដែលមានក្នុង App ស្រាប់ ហើយទាញយកតាម 4G/5G ឬ Wi-Fi ម្ដងគត់ (~109 MB)។
class KhmerFemaleTtsService {
  static const String _repoBaseUrl =
      'https://huggingface.co/sengtha/khmer-tts-female-v2/resolve/main';

  static const List<RemoteModelFile> _requiredFiles = <RemoteModelFile>[
    RemoteModelFile(
      url: '$_repoBaseUrl/tts_meta.json',
      fileName: 'tts_meta.json',
      approxBytes: 2000,
      minValidBytes: 100,
    ),
    RemoteModelFile(
      url: '$_repoBaseUrl/khmer_tts_ls100.onnx',
      fileName: 'khmer_tts_ls100.onnx',
      approxBytes: 114690000,
      minValidBytes: 1024 * 1024,
    ),
  ];

  final OnnxRuntime _ort = OnnxRuntime();
  OrtSession? _session;
  KhmerV2MetaTokenizer? _tokenizer;

  Future<Directory> _getModelDir() async {
    final Directory supportDir = await getApplicationSupportDirectory();
    return Directory(p.join(supportDir.path, 'khmer_female_v2'));
  }

  Future<bool> isModelDownloaded() async {
    final Directory dir = await _getModelDir();
    return HttpModelDownloader.areAllFilesReady(dir, _requiredFiles);
  }

  Future<int> getDownloadedBytes() async {
    final Directory dir = await _getModelDir();
    return HttpModelDownloader.totalDownloadedBytes(dir, _requiredFiles);
  }

  Future<void> downloadModelsIfNeeded({
    void Function(ModelDownloadProgress progress)? onProgress,
  }) async {
    final Directory dir = await _getModelDir();
    await HttpModelDownloader.downloadMissingFiles(
      targetDir: dir,
      files: _requiredFiles,
      onProgress: onProgress,
    );
  }

  Future<void> init() async {
    if (_session != null && _tokenizer != null) return;

    final Directory dir = await _getModelDir();
    final File metaFile = File(p.join(dir.path, 'tts_meta.json'));
    if (!await metaFile.exists()) {
      throw StateError('khmer_female_v2 tts_meta.json not found.');
    }

    final Map<String, dynamic> metaJson =
        jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>;
    _tokenizer = KhmerV2MetaTokenizer.fromJsonMap(metaJson);

    final OrtSessionOptions options = OrtSessionOptions(
      intraOpNumThreads: 2,
      interOpNumThreads: 1,
    );
    _session = await _ort.createSession(
      p.join(dir.path, 'khmer_tts_ls100.onnx'),
      options: options,
    );
  }

  /// បម្លែងអត្ថបទខ្មែរទៅជា `.wav` (`22050 Hz` Mono) ដោយសំឡេងស្រី `khmer_tts_ls100.onnx`
  /// — ត្រឡប់ `false` ប្រសិនបើអត្ថបទគ្មានតួអក្សរខ្មែរគ្រប់គ្រាន់ (ដើម្បីឱ្យ Pipeline Fallback ទៅ `mms-tts`)
  Future<bool> synthesizeToWav({
    required String text,
    required String outputWavPath,
  }) async {
    final OrtSession? session = _session;
    final KhmerV2MetaTokenizer? tokenizer = _tokenizer;
    if (session == null || tokenizer == null) return false;

    final List<int> tokenIds = tokenizer.encode(text);
    if (tokenIds.isEmpty) return false;

    OrtValue? xTensor;
    OrtValue? lenTensor;
    try {
      xTensor = await OrtValue.fromList(
        Int64List.fromList(tokenIds),
        <int>[1, tokenIds.length],
      );
      lenTensor = await OrtValue.fromList(
        Int64List.fromList(<int>[tokenIds.length]),
        <int>[1],
      );

      final Map<String, OrtValue> outputs = await session.run(<String, OrtValue>{
        'x': xTensor,
        'x_lengths': lenTensor,
      });

      final OrtValue yTensor = outputs['y'] ?? outputs.values.first;
      final List<dynamic> flat = await yTensor.asFlattenedList();
      final List<double> samples =
          flat.map((dynamic v) => (v as num).toDouble()).toList();
      for (final OrtValue val in outputs.values) {
        await val.dispose();
      }

      if (samples.length < 400) return false;
      return await HttpModelDownloader.writeMono16BitWav(
        outputPath: outputWavPath,
        floatSamples: samples,
        sampleRate: tokenizer.sampleRate,
      );
    } catch (_) {
      return false;
    } finally {
      await xTensor?.dispose();
      await lenTensor?.dispose();
    }
  }

  Future<void> release() async {
    await _session?.close();
    _session = null;
    _tokenizer = null;
  }
}
