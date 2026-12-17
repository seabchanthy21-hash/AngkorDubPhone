import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// ព័ត៌មានវឌ្ឍនភាពពេលទាញយក Model NLLB-200 តាម 4G/5G ឬ Wi-Fi
class ModelDownloadProgress {
  const ModelDownloadProgress({
    required this.downloadedBytes,
    required this.totalBytes,
    required this.currentFileName,
  });

  final int downloadedBytes;
  final int totalBytes;
  final String currentFileName;

  double get fraction =>
      totalBytes > 0 ? (downloadedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

  double get downloadedMb => downloadedBytes / (1024 * 1024);
  double get totalMb => totalBytes / (1024 * 1024);
}

/// Tokenizer BPE របស់ NLLB-200 (`tokenizer.json`) សម្រាប់បកប្រែ ចិន (`zho_Hans`) ➔ ខ្មែរ (`khm_Khmr`)
class NllbBpeTokenizer {
  NllbBpeTokenizer._({
    required Map<String, int> vocab,
    required Map<int, String> reverseVocab,
    required Map<String, int> mergeRanks,
    required this.bosId,
    required this.padId,
    required this.eosId,
    required this.unkId,
    required this.zhoHansId,
    required this.khmKhmrId,
  })  : _vocab = vocab,
        _reverseVocab = reverseVocab,
        _mergeRanks = mergeRanks;

  factory NllbBpeTokenizer.fromJsonMap(Map<String, dynamic> root) {
    final Map<String, dynamic> model = root['model'] as Map<String, dynamic>;
    final Map<String, dynamic> rawVocab =
        model['vocab'] as Map<String, dynamic>;

    final Map<String, int> vocab = <String, int>{};
    final Map<int, String> reverseVocab = <int, String>{};
    for (final MapEntry<String, dynamic> e in rawVocab.entries) {
      final int id = (e.value as num).toInt();
      vocab[e.key] = id;
      reverseVocab[id] = e.key;
    }

    // បញ្ចូល Special tokens & Language IDs ពី added_tokens (zho_Hans, khm_Khmr...)
    final List<dynamic> added =
        (root['added_tokens'] as List<dynamic>?) ?? const <dynamic>[];
    for (final dynamic item in added) {
      if (item is Map<String, dynamic>) {
        final String? content = item['content'] as String?;
        final int? id = (item['id'] as num?)?.toInt();
        if (content != null && id != null) {
          vocab[content] = id;
          reverseVocab[id] = content;
        }
      }
    }

    final List<dynamic> rawMerges =
        (model['merges'] as List<dynamic>?) ?? const <dynamic>[];
    final Map<String, int> mergeRanks = <String, int>{};
    for (int i = 0; i < rawMerges.length; i++) {
      final dynamic m = rawMerges[i];
      if (m is String) {
        mergeRanks[m] = i;
      } else if (m is List && m.length == 2) {
        mergeRanks['${m[0]} ${m[1]}'] = i;
      }
    }

    return NllbBpeTokenizer._(
      vocab: vocab,
      reverseVocab: reverseVocab,
      mergeRanks: mergeRanks,
      bosId: vocab['<s>'] ?? 0,
      padId: vocab['<pad>'] ?? 1,
      eosId: vocab['</s>'] ?? 2,
      unkId: vocab['<unk>'] ?? 3,
      zhoHansId: vocab['zho_Hans'] ?? 256200,
      khmKhmrId: vocab['khm_Khmr'] ?? 256092,
    );
  }

  final Map<String, int> _vocab;
  final Map<int, String> _reverseVocab;
  final Map<String, int> _mergeRanks;

  final int bosId;
  final int padId;
  final int eosId;
  final int unkId;
  final int zhoHansId;
  final int khmKhmrId;

  /// បម្លែងប្រយោគភាសាចិនទៅជា `[zho_Hans, ...BPE tokens..., </s>]`
  List<int> encodeChinese(String text) {
    final String normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return <int>[zhoHansId, eosId];

    // NLLB Metaspace: add_prefix_space=true, replacement='▁'
    final String metaspaceText = '▁${normalized.replaceAll(' ', '▁')}';
    final List<String> pieces = metaspaceText.runes
        .map((int r) => String.fromCharCode(r))
        .toList(growable: true);

    // អនុវត្ត BPE Pair Merging តាមលំដាប់ Rank ទាបបំផុត
    while (pieces.length > 1) {
      int bestRank = 0x7fffffff;
      int bestIndex = -1;
      for (int i = 0; i < pieces.length - 1; i++) {
        final int? rank = _mergeRanks['${pieces[i]} ${pieces[i + 1]}'];
        if (rank != null && rank < bestRank) {
          bestRank = rank;
          bestIndex = i;
        }
      }
      if (bestIndex == -1) break;

      final String merged = pieces[bestIndex] + pieces[bestIndex + 1];
      pieces[bestIndex] = merged;
      pieces.removeAt(bestIndex + 1);
    }

    final List<int> ids = <int>[zhoHansId];
    for (final String sym in pieces) {
      ids.add(_vocab[sym] ?? unkId);
    }
    ids.add(eosId);
    return ids;
  }

  /// បម្លែង Token IDs ភាសាខ្មែរត្រឡប់ទៅជាអក្សរខ្មែរ (`▁` -> space)
  String decodeKhmer(List<int> tokenIds) {
    final StringBuffer buf = StringBuffer();
    for (final int id in tokenIds) {
      if (id == bosId || id == padId || id == eosId || id == unkId) continue;
      if (id >= 256001) continue; // រំលង FLORES language code & <mask>
      final String? tok = _reverseVocab[id];
      if (tok == null || tok.isEmpty) continue;
      buf.write(tok);
    }
    return buf.toString().replaceAll('▁', ' ').trim();
  }
}

/// ព័ត៌មាន File ទាំង ៦ របស់ Model `boat1603/nllb-200-distilled-600M-mobile`
class _NllbRemoteFile {
  const _NllbRemoteFile(this.name, this.approxBytes);
  final String name;
  final int approxBytes;
}

/// ម៉ាស៊ីនបកប្រែ **ចិន (`zho_Hans`) ➔ ខ្មែរ (`khm_Khmr`) ដោយផ្ទាល់ ១ តង់** ១០០% Offline
///
/// ប្រើ `boat1603/nllb-200-distilled-600M-mobile` (INT8 ONNX ប្រើ Memory-mapped `.bin`)
/// តាមរយៈ `flutter_onnxruntime` និងទាញយកតាម Dart `HttpClient` ដែលដើរ **ទាំង 4G/5G និង Wi-Fi**។
class NllbKhmerTranslator {
  static const String _repoBaseUrl =
      'https://huggingface.co/boat1603/nllb-200-distilled-600M-mobile/resolve/main';
  static const int _numDecoderLayers = 12;

  static const List<_NllbRemoteFile> _requiredFiles = <_NllbRemoteFile>[
    _NllbRemoteFile('tokenizer.json', 17300000),
    _NllbRemoteFile('encoder.onnx', 4600000),
    _NllbRemoteFile('decoder.onnx', 10000000),
    _NllbRemoteFile('encoder.bin', 155400000),
    _NllbRemoteFile('decoder.bin', 208500000),
    _NllbRemoteFile('shared.bin', 262300000),
  ];

  static int get totalEstimatedBytes =>
      _requiredFiles.fold<int>(0, (int sum, _NllbRemoteFile f) => sum + f.approxBytes);

  final OnnxRuntime _ort = OnnxRuntime();
  OrtSession? _encoderSession;
  OrtSession? _decoderSession;
  NllbBpeTokenizer? _tokenizer;

  Future<Directory> _getModelDir() async {
    final Directory supportDir = await getApplicationSupportDirectory();
    final Directory dir = Directory(p.join(supportDir.path, 'nllb_zh_km'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// ពិនិត្យថាតើ File ទាំង ៦ របស់ NLLB-200 មានក្នុងម៉ាស៊ីនពេញលេញហើយឬនៅ
  Future<bool> isModelDownloaded() async {
    final Directory dir = await _getModelDir();
    for (final _NllbRemoteFile item in _requiredFiles) {
      final File f = File(p.join(dir.path, item.name));
      if (!await f.exists() || await f.length() < 1024) {
        return false;
      }
    }
    return true;
  }

  /// ទាញយក Model NLLB-200 (~628 MB) តាម Dart `HttpClient`
  /// — អាចប្រើបាន **ទាំងអ៊ីនធឺណិតទូរស័ព្ទ (4G/5G) និង Wi-Fi** (រំលង File ដែលទាញរួចហើយ)
  Future<void> downloadModelsIfNeeded({
    void Function(ModelDownloadProgress progress)? onProgress,
  }) async {
    final Directory dir = await _getModelDir();
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);

    try {
      int completedBytesBeforeCurrent = 0;

      // គណនាទំហំ File ដែលមានស្រាប់ជាមុន
      final Map<String, int> existingSizes = <String, int>{};
      int totalTargetBytes = 0;
      for (final _NllbRemoteFile item in _requiredFiles) {
        final File f = File(p.join(dir.path, item.name));
        if (await f.exists() && await f.length() > 1024) {
          final int len = await f.length();
          existingSizes[item.name] = len;
          completedBytesBeforeCurrent += len;
          totalTargetBytes += len;
        } else {
          totalTargetBytes += item.approxBytes;
        }
      }

      if (existingSizes.length == _requiredFiles.length) {
        onProgress?.call(
          ModelDownloadProgress(
            downloadedBytes: totalTargetBytes,
            totalBytes: totalTargetBytes,
            currentFileName: 'Ready',
          ),
        );
        return;
      }

      for (final _NllbRemoteFile item in _requiredFiles) {
        if (existingSizes.containsKey(item.name)) continue;

        final File destFile = File(p.join(dir.path, item.name));
        final File partFile = File('${destFile.path}.part');
        if (await partFile.exists()) {
          await partFile.delete();
        }

        final Uri url = Uri.parse('$_repoBaseUrl/${item.name}');
        final HttpClientRequest request = await client.getUrl(url);
        request.followRedirects = true;
        final HttpClientResponse response = await request.close();

        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException(
            'HTTP ${response.statusCode} downloading ${item.name}',
            uri: url,
          );
        }

        final int contentLen = response.contentLength;
        if (contentLen > 0) {
          // កែតម្រូវទំហំសរុបឱ្យត្រូវតាម Content-Length ពិត
          totalTargetBytes = totalTargetBytes - item.approxBytes + contentLen;
        }

        final IOSink sink = partFile.openWrite();
        int fileReceived = 0;
        DateTime lastEmit = DateTime.fromMillisecondsSinceEpoch(0);

        try {
          await for (final List<int> chunk in response) {
            sink.add(chunk);
            fileReceived += chunk.length;
            final DateTime now = DateTime.now();
            if (now.difference(lastEmit).inMilliseconds >= 180) {
              lastEmit = now;
              onProgress?.call(
                ModelDownloadProgress(
                  downloadedBytes: completedBytesBeforeCurrent + fileReceived,
                  totalBytes: totalTargetBytes,
                  currentFileName: item.name,
                ),
              );
            }
          }
          await sink.flush();
        } finally {
          await sink.close();
        }

        if (contentLen > 0 && fileReceived != contentLen) {
          await partFile.delete();
          throw HttpException(
            'Incomplete download for ${item.name} ($fileReceived/$contentLen bytes)',
            uri: url,
          );
        }

        await partFile.rename(destFile.path);
        completedBytesBeforeCurrent += fileReceived;
        onProgress?.call(
          ModelDownloadProgress(
            downloadedBytes: completedBytesBeforeCurrent,
            totalBytes: totalTargetBytes,
            currentFileName: item.name,
          ),
        );
      }
    } finally {
      client.close(force: true);
    }
  }

  /// បើក ONNX Sessions សម្រាប់ Encoder/Decoder និងផ្ទុក Tokenizer
  Future<void> init() async {
    if (_encoderSession != null && _decoderSession != null && _tokenizer != null) {
      return;
    }

    final Directory dir = await _getModelDir();
    final File tokFile = File(p.join(dir.path, 'tokenizer.json'));
    if (!await tokFile.exists()) {
      throw StateError('NLLB tokenizer.json not found. Download models first.');
    }

    final String tokJsonStr = await tokFile.readAsString();
    final Map<String, dynamic> tokMap =
        jsonDecode(tokJsonStr) as Map<String, dynamic>;
    _tokenizer = NllbBpeTokenizer.fromJsonMap(tokMap);

    final OrtSessionOptions options = OrtSessionOptions(
      intraOpNumThreads: 2,
      interOpNumThreads: 1,
    );
    _encoderSession = await _ort.createSession(
      p.join(dir.path, 'encoder.onnx'),
      options: options,
    );
    _decoderSession = await _ort.createSession(
      p.join(dir.path, 'decoder.onnx'),
      options: options,
    );
  }

  /// បកប្រែប្រយោគភាសាចិន ➔ ភាសាខ្មែរ ដោយផ្ទាល់ ១ តង់ (Greedy + KV Cache)
  Future<String> translateChineseToKhmer(
    String chineseText, {
    int maxNewTokens = 96,
  }) async {
    final OrtSession? encoder = _encoderSession;
    final OrtSession? decoder = _decoderSession;
    final NllbBpeTokenizer? tokenizer = _tokenizer;
    if (encoder == null || decoder == null || tokenizer == null) {
      throw StateError('NllbKhmerTranslator is not initialized.');
    }

    final String clean = chineseText.trim();
    if (clean.isEmpty) return '';

    final List<int> srcIds = tokenizer.encodeChinese(clean);
    final int srcLen = srcIds.length;
    final List<int> attnMask = List<int>.filled(srcLen, 1);

    OrtValue? srcTensor;
    OrtValue? maskTensor;
    OrtValue? encoderHidden;
    OrtValue? useCacheFalse;
    OrtValue? useCacheTrue;
    OrtValue? emptyPastTensor;

    final List<OrtValue> encoderKvCache = <OrtValue>[];
    List<OrtValue> decoderKvCache = <OrtValue>[];

    try {
      srcTensor = await OrtValue.fromList(
        Int64List.fromList(srcIds),
        <int>[1, srcLen],
      );
      maskTensor = await OrtValue.fromList(
        Int64List.fromList(attnMask),
        <int>[1, srcLen],
      );

      final Map<String, OrtValue> encOut = await encoder.run(<String, OrtValue>{
        'input_ids': srcTensor,
        'attention_mask': maskTensor,
      });
      encoderHidden = encOut['last_hidden_state'] ?? encOut.values.first;

      useCacheFalse = await OrtValue.fromList(<bool>[false], <int>[1]);
      useCacheTrue = await OrtValue.fromList(<bool>[true], <int>[1]);
      emptyPastTensor = await OrtValue.fromList(
        Float32List(0),
        <int>[1, 16, 0, 64],
      );

      final List<int> generatedIds = <int>[];
      int currentToken = tokenizer.khmKhmrId;

      // ជំហានទី 0៖ use_cache_branch = false ជាមួយ [</s>, khm_Khmr]
      OrtValue? decInputTensor;
      Map<String, OrtValue>? decOut;
      try {
        decInputTensor = await OrtValue.fromList(
          Int64List.fromList(<int>[tokenizer.eosId, tokenizer.khmKhmrId]),
          <int>[1, 2],
        );

        final Map<String, OrtValue> decInputs = <String, OrtValue>{
          'encoder_attention_mask': maskTensor,
          'input_ids': decInputTensor,
          'encoder_hidden_states': encoderHidden,
          'use_cache_branch': useCacheFalse,
        };
        for (int l = 0; l < _numDecoderLayers; l++) {
          decInputs['past_key_values.$l.decoder.key'] = emptyPastTensor;
          decInputs['past_key_values.$l.decoder.value'] = emptyPastTensor;
          decInputs['past_key_values.$l.encoder.key'] = emptyPastTensor;
          decInputs['past_key_values.$l.encoder.value'] = emptyPastTensor;
        }

        decOut = await decoder.run(decInputs);
        final OrtValue nextTokTensor = decOut['next_token'] ?? decOut.values.first;
        final List<dynamic> nextFlat = await nextTokTensor.asFlattenedList();
        currentToken = (nextFlat.last as num).toInt();
        await nextTokTensor.dispose();

        for (int l = 0; l < _numDecoderLayers; l++) {
          decoderKvCache.add(decOut['present.$l.decoder.key']!);
          decoderKvCache.add(decOut['present.$l.decoder.value']!);
          encoderKvCache.add(decOut['present.$l.encoder.key']!);
          encoderKvCache.add(decOut['present.$l.encoder.value']!);
        }
      } finally {
        await decInputTensor?.dispose();
      }

      // ជំហានទី 1..N៖ use_cache_branch = true ដើម្បីល្បឿនលឿនជាមួយ KV Cache
      for (int step = 0; step < maxNewTokens; step++) {
        if (currentToken == tokenizer.eosId) break;
        generatedIds.add(currentToken);

        OrtValue? stepInputTensor;
        Map<String, OrtValue>? stepOut;
        try {
          stepInputTensor = await OrtValue.fromList(
            Int64List.fromList(<int>[currentToken]),
            <int>[1, 1],
          );

          final Map<String, OrtValue> stepInputs = <String, OrtValue>{
            'encoder_attention_mask': maskTensor,
            'input_ids': stepInputTensor,
            'encoder_hidden_states': encoderHidden,
            'use_cache_branch': useCacheTrue,
          };
          for (int l = 0; l < _numDecoderLayers; l++) {
            stepInputs['past_key_values.$l.decoder.key'] = decoderKvCache[l * 2];
            stepInputs['past_key_values.$l.decoder.value'] =
                decoderKvCache[l * 2 + 1];
            stepInputs['past_key_values.$l.encoder.key'] = encoderKvCache[l * 2];
            stepInputs['past_key_values.$l.encoder.value'] =
                encoderKvCache[l * 2 + 1];
          }

          stepOut = await decoder.run(stepInputs);
          final OrtValue nextTokTensor =
              stepOut['next_token'] ?? stepOut.values.first;
          final List<dynamic> nextFlat = await nextTokTensor.asFlattenedList();
          currentToken = (nextFlat.last as num).toInt();
          await nextTokTensor.dispose();

          final List<OrtValue> nextDecoderCache = <OrtValue>[];
          for (int l = 0; l < _numDecoderLayers; l++) {
            nextDecoderCache.add(stepOut['present.$l.decoder.key']!);
            nextDecoderCache.add(stepOut['present.$l.decoder.value']!);
            // លុប encoder present លើ step >= 1 ភ្លាមៗ (ព្រោះ encoderKvCache មិនប្រែប្រួលទេ)
            await stepOut['present.$l.encoder.key']?.dispose();
            await stepOut['present.$l.encoder.value']?.dispose();
          }

          // លុប decoder cache ចាស់មុននឹងជំនួស
          for (final OrtValue oldV in decoderKvCache) {
            await oldV.dispose();
          }
          decoderKvCache = nextDecoderCache;
        } finally {
          await stepInputTensor?.dispose();
        }
      }

      return tokenizer.decodeKhmer(generatedIds);
    } finally {
      await srcTensor?.dispose();
      await maskTensor?.dispose();
      await encoderHidden?.dispose();
      await useCacheFalse?.dispose();
      await useCacheTrue?.dispose();
      await emptyPastTensor?.dispose();
      for (final OrtValue v in encoderKvCache) {
        await v.dispose();
      }
      for (final OrtValue v in decoderKvCache) {
        await v.dispose();
      }
    }
  }

  /// បិទ Sessions និងសម្អាត Tokenizer ពី RAM
  Future<void> release() async {
    await _encoderSession?.close();
    await _decoderSession?.close();
    _encoderSession = null;
    _decoderSession = null;
    _tokenizer = null;
  }
}
