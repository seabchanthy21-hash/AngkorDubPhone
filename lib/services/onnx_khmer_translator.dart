import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

/// ម៉ាស៊ីនបកប្រែភាសា អង់គ្លេស ➔ ខ្មែរ ១០០% Offline ដោយប្រើ `flutter_onnxruntime`
/// និង Model `Helsinki-NLP/opus-mt-en-mkh` (INT8 Quantized ONNX)។
class OnnxKhmerTranslator {
  final OnnxRuntime _ort = OnnxRuntime();

  OrtSession? _encoderSession;
  OrtSession? _decoderSession;
  late Map<String, int> _vocab;
  late Map<int, String> _reverseVocab;
  late List<String> _sortedTokens;

  int _eosTokenId = 0;
  int _padTokenId = 56074;
  int _unkTokenId = 1;

  static final RegExp _specialTokenRegex = RegExp(r'<[^>]+>|>>[^<]+<<');

  /// ផ្ទុក Vocabulary និងបង្កើត ONNX Runtime Sessions សម្រាប់ Encoder និង Decoder
  Future<void> init({String modelBasePath = 'assets/en_khm_mt'}) async {
    final String base = modelBasePath.endsWith('/')
        ? modelBasePath.substring(0, modelBasePath.length - 1)
        : modelBasePath;

    final String vocabStr = await rootBundle.loadString('$base/vocab.json');
    final Map<String, dynamic> vocabJson =
        jsonDecode(vocabStr) as Map<String, dynamic>;
    _vocab = vocabJson.map(
      (String k, dynamic v) => MapEntry<String, int>(k, (v as num).toInt()),
    );
    _reverseVocab = <int, String>{
      for (final MapEntry<String, int> e in _vocab.entries) e.value: e.key,
    };
    _sortedTokens = _vocab.keys.toList()
      ..sort((String a, String b) => b.length.compareTo(a.length));

    _eosTokenId = _vocab['</s>'] ?? 0;
    _unkTokenId = _vocab['<unk>'] ?? 1;
    _padTokenId = _vocab['<pad>'] ?? 56074;

    try {
      final String genCfgStr =
          await rootBundle.loadString('$base/generation_config.json');
      final Map<String, dynamic> gc =
          jsonDecode(genCfgStr) as Map<String, dynamic>;
      if (gc['eos_token_id'] is num) {
        _eosTokenId = (gc['eos_token_id'] as num).toInt();
      }
      if (gc['pad_token_id'] is num) {
        _padTokenId = (gc['pad_token_id'] as num).toInt();
      }
    } catch (_) {}

    final OrtSessionOptions options = OrtSessionOptions(
      intraOpNumThreads: 2,
      interOpNumThreads: 1,
    );
    _encoderSession = await _ort.createSessionFromAsset(
      '$base/encoder_model.onnx',
      options: options,
    );
    _decoderSession = await _ort.createSessionFromAsset(
      '$base/decoder_model.onnx',
      options: options,
    );
  }

  /// បកប្រែប្រយោគភាសាអង់គ្លេសទៅជាភាសាខ្មែរ ដោយប្រើសញ្ញាសម្គាល់ `>>khm<<`
  Future<String> translateToKhmer(
    String englishText, {
    int maxNewTokens = 96,
  }) async {
    final OrtSession? encoder = _encoderSession;
    final OrtSession? decoder = _decoderSession;
    if (encoder == null || decoder == null) {
      throw StateError('OnnxKhmerTranslator is not initialized.');
    }

    final String clean = englishText.trim();
    if (clean.isEmpty) return '';

    final List<int> inputIds = _tokenize('>>khm<< $clean');
    final int seqLen = inputIds.length;
    final List<int> attentionMask = List<int>.filled(seqLen, 1);

    OrtValue? inputTensor;
    OrtValue? maskTensor;
    OrtValue? encoderHiddenStates;

    try {
      inputTensor = await OrtValue.fromList(
        Int64List.fromList(inputIds),
        <int>[1, seqLen],
      );
      maskTensor = await OrtValue.fromList(
        Int64List.fromList(attentionMask),
        <int>[1, seqLen],
      );

      final Map<String, OrtValue> encOut = await encoder.run(<String, OrtValue>{
        'input_ids': inputTensor,
        'attention_mask': maskTensor,
      });
      encoderHiddenStates = encOut.values.first;

      final List<int> decoderInputIds = <int>[_padTokenId];
      final List<int> generatedIds = <int>[];

      // Greedy auto-regressive decoding ម្ដងមួយ Token រហូតដល់ </s> ឬ maxNewTokens
      for (int step = 0; step < maxNewTokens; step++) {
        OrtValue? decInputTensor;
        Map<String, OrtValue>? decOut;
        try {
          decInputTensor = await OrtValue.fromList(
            Int64List.fromList(decoderInputIds),
            <int>[1, decoderInputIds.length],
          );

          decOut = await decoder.run(<String, OrtValue>{
            'input_ids': decInputTensor,
            'encoder_hidden_states': encoderHiddenStates,
            'encoder_attention_mask': maskTensor,
          });

          final OrtValue logitsTensor = decOut.values.first;
          final List<int> shape = logitsTensor.shape;
          final int vocabSize = shape.isNotEmpty ? shape.last : _vocab.length;
          final int timeSteps = shape.length >= 2 ? shape[1] : decoderInputIds.length;
          final List<dynamic> flat = await logitsTensor.asFlattenedList();

          final int startOffset = (timeSteps - 1) * vocabSize;
          int bestId = _eosTokenId;
          double bestScore = double.negativeInfinity;
          for (int i = 0; i < vocabSize; i++) {
            final double val = (flat[startOffset + i] as num).toDouble();
            if (val > bestScore) {
              bestScore = val;
              bestId = i;
            }
          }

          if (bestId == _eosTokenId) break;
          generatedIds.add(bestId);
          decoderInputIds.add(bestId);
        } finally {
          await decInputTensor?.dispose();
          if (decOut != null) {
            for (final OrtValue v in decOut.values) {
              await v.dispose();
            }
          }
        }
      }

      return _detokenize(generatedIds);
    } finally {
      await inputTensor?.dispose();
      await maskTensor?.dispose();
      await encoderHiddenStates?.dispose();
    }
  }

  List<int> _tokenize(String text) {
    final String normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return <int>[_eosTokenId];

    final List<int> tokenIds = <int>[];
    int pos = 0;
    while (pos < normalized.length) {
      final Match? special = _specialTokenRegex.matchAsPrefix(normalized, pos);
      if (special != null) {
        final String specialTok = special.group(0)!;
        if (_vocab.containsKey(specialTok)) {
          tokenIds.add(_vocab[specialTok]!);
          pos += specialTok.length;
          while (pos < normalized.length && normalized[pos] == ' ') {
            pos++;
          }
          continue;
        }
      }

      bool matched = false;
      for (final String tok in _sortedTokens) {
        if (tok.startsWith('▁')) {
          final String plainTok = tok.substring(1);
          if ((pos == 0 || normalized[pos - 1] == ' ') &&
              pos + plainTok.length <= normalized.length &&
              normalized.substring(pos, pos + plainTok.length) == plainTok) {
            tokenIds.add(_vocab[tok]!);
            pos += plainTok.length;
            matched = true;
            break;
          }
        }
        if (pos + tok.length <= normalized.length &&
            normalized.substring(pos, pos + tok.length) == tok) {
          tokenIds.add(_vocab[tok]!);
          pos += tok.length;
          matched = true;
          break;
        }
      }

      if (!matched) {
        tokenIds.add(_unkTokenId);
        pos += 1;
      } else {
        while (pos < normalized.length && normalized[pos] == ' ') {
          pos++;
        }
      }
    }

    tokenIds.add(_eosTokenId);
    return tokenIds;
  }

  String _detokenize(List<int> tokenIds) {
    final StringBuffer buffer = StringBuffer();
    for (final int id in tokenIds) {
      final String tok = _reverseVocab[id] ?? '';
      if (tok.isEmpty ||
          tok == '</s>' ||
          tok == '<pad>' ||
          tok == '<unk>' ||
          (tok.startsWith('<') && tok.endsWith('>'))) {
        continue;
      }
      if (tok.startsWith('▁')) {
        if (buffer.isNotEmpty) buffer.write(' ');
        buffer.write(tok.substring(1));
      } else {
        buffer.write(tok);
      }
    }
    return buffer.toString().trim();
  }

  /// បិទ Sessions ទាំងអស់ដើម្បីដោះលែង RAM
  Future<void> release() async {
    await _encoderSession?.close();
    await _decoderSession?.close();
    _encoderSession = null;
    _decoderSession = null;
  }
}
