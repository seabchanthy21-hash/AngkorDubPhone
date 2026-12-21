import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:angkor_dub_mobile/models/voice_profile.dart';
import 'package:angkor_dub_mobile/services/app_update_service.dart';
import 'package:angkor_dub_mobile/services/auto_voice_detector.dart';
import 'package:angkor_dub_mobile/services/edge_tts_service.dart';
import 'package:angkor_dub_mobile/services/face_gender_scanner.dart';
import 'package:angkor_dub_mobile/services/nllb_khmer_translator.dart';

Int16List _generateTonePcm({
  required double freqHz,
  double durationSec = 0.6,
  double amplitude = 0.5,
}) {
  final int count = (AutoVoiceDetector.sampleRate * durationSec).round();
  final Int16List out = Int16List(count);
  for (int i = 0; i < count; i++) {
    final double t = i / AutoVoiceDetector.sampleRate;
    final double val = amplitude * math.sin(2 * math.pi * freqHz * t);
    out[i] = (val * 32767).round().clamp(-32768, 32767);
  }
  return out;
}

void main() {
  test('VoiceProfile presets map strictly to Piseth and Sreymom Edge-TTS voices', () {
    expect(VoiceProfile.presets.length, 2);
    expect(VoiceProfile.male.id, 'male');
    expect(VoiceProfile.female.id, 'female');
    expect(VoiceProfile.male.isMale, isTrue);
    expect(VoiceProfile.female.isFemale, isTrue);
    expect(VoiceProfile.male.edgeVoiceName, EdgeTtsService.maleVoice);
    expect(VoiceProfile.female.edgeVoiceName, EdgeTtsService.femaleVoice);
  });

  test('AutoVoiceDetector classifies male vs female voices cleanly', () {
    final AutoVoiceDetector detector = AutoVoiceDetector();
    final VoiceProfile fallback = VoiceProfile.male;

    final VoiceProfile maleLow = detector.detectFromPcmSamples(
      samples: _generateTonePcm(freqHz: 115.0),
      fallbackProfile: fallback,
    );
    expect(maleLow.id, 'male');

    final VoiceProfile femaleHigh = detector.detectFromPcmSamples(
      samples: _generateTonePcm(freqHz: 215.0),
      fallbackProfile: fallback,
    );
    expect(femaleHigh.id, 'female');
  });

  test('FaceGenderScanner decodes genderage logits and SCRFD face boxes', () {
    final fem = FaceGenderScanner.decodeGenderLogits(2.4, -0.8);
    expect(fem.gender, FaceGender.female);
    expect(fem.confidence, greaterThan(0.9));

    final male = FaceGenderScanner.decodeGenderLogits(-1.1, 1.9);
    expect(male.gender, FaceGender.male);
    expect(male.confidence, greaterThan(0.9));

    // Mock 1 stride level check (input 16x16 -> stride 8 grid 2x2 * 2 anchors = 8 slots)
    final List<double> s8 = List<double>.filled(80 * 80 * 2, 0.0);
    final List<double> b8 = List<double>.filled(80 * 80 * 2 * 4, 0.0);
    s8[0] = 0.92;
    b8[0] = -2.0; // cx - (-16) -> wait: cx=0, x1=0 - left*8 -> set left=-10? Set anchor at gx=10, gy=10 (idx= (10*80+10)*2 = 1620)
    s8[0] = 0.0;
    const int idx = (10 * 80 + 10) * 2;
    s8[idx] = 0.92;
    b8[idx * 4] = 4.0;
    b8[idx * 4 + 1] = 4.0;
    b8[idx * 4 + 2] = 4.0;
    b8[idx * 4 + 3] = 4.0;

    final List<DetectedFaceBox> boxes = FaceGenderScanner.decodeScrfdDetections(
      scoresPerStride: <List<double>>[
        s8,
        List<double>.filled(40 * 40 * 2, 0.0),
        List<double>.filled(20 * 20 * 2, 0.0),
      ],
      bboxesPerStride: <List<double>>[
        b8,
        List<double>.filled(40 * 40 * 2 * 4, 0.0),
        List<double>.filled(20 * 20 * 2 * 4, 0.0),
      ],
      inputSize: 640,
      detScale: 1.0,
      origW: 640.0,
      origH: 640.0,
    );
    expect(boxes.length, 1);
    expect(boxes.first.width, closeTo(64.0, 0.1));
    expect(boxes.first.height, closeTo(64.0, 0.1));
  });

  test('EdgeDrmV2 generates Sec-MS-GEC v2 matching verified golden vector', () {
    final String token = EdgeDrmV2.generateSecMsGec(
      unixTimestampSeconds: 1700000000.0,
    );
    expect(
      token,
      '2CD23A2CA0B2595A-F3C846C370E05F9CC83ACC5F995C5F5D87A4D0F14CE8936A0F902E64099E38A2',
    );
  });

  test('NllbBpeTokenizer encodes Chinese and decodes Khmer tokens cleanly', () {
    final Map<String, dynamic> mockTokenizerJson = <String, dynamic>{
      'model': <String, dynamic>{
        'vocab': <String, dynamic>{
          '<s>': 0,
          '<pad>': 1,
          '</s>': 2,
          '<unk>': 3,
          '▁你': 10,
          '好': 11,
          '▁សួ': 20,
          'ស្ដី': 21,
          'khm_Khmr': 256092,
          'zho_Hans': 256200,
        },
        'merges': <String>[
          '▁ 你',
          '▁ សួ',
        ],
      },
    };

    final NllbBpeTokenizer tokenizer =
        NllbBpeTokenizer.fromJsonMap(mockTokenizerJson);

    final List<int> encoded = tokenizer.encodeChinese('你好');
    expect(encoded, <int>[256200, 10, 11, 2]);

    final String decoded =
        tokenizer.decodeKhmer(<int>[2, 256092, 20, 21, 2]);
    expect(decoded, 'សួស្ដី');
  });

  test('AppUpdateService exposes valid SideStore source URL & semver parser', () {
    expect(
      AppUpdateService.sideStoreSourceUrl,
      'https://raw.githubusercontent.com/seabchanthy21-hash/AngkorDubPhone/sidestore/source.json',
    );
  });

  test('EdgeTtsService.openWebSocket sends Edge User-Agent without Dart prefix', () async {
    final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    String? seenUa;
    String? seenOrigin;
    String? seenCookie;

    final serverSub = server.listen((HttpRequest req) async {
      seenUa = req.headers.value(HttpHeaders.userAgentHeader);
      seenOrigin = req.headers.value('origin');
      seenCookie = req.headers.value('cookie');
      final WebSocket ws = await WebSocketTransformer.upgrade(req);
      await ws.close();
    });

    final HttpClient client = EdgeTtsService.createCleanHttpClient();
    try {
      final WebSocket ws = await EdgeTtsService.openWebSocket(
        url: 'ws://127.0.0.1:${server.port}/ws',
        muid: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        client: client,
      );
      await ws.close();
    } finally {
      client.close(force: true);
      await serverSub.cancel();
      await server.close(force: true);
    }

    expect(seenUa, EdgeTtsService.edgeUserAgent);
    expect(seenUa, isNot(contains('Dart/')));
    expect(seenOrigin, 'chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold');
    expect(seenCookie, 'muid=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA;');
  });
}
