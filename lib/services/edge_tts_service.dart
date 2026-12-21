import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// ម៉ាស៊ីនគណនា Token សុវត្ថិភាព `Sec-MS-GEC v2` (CS64 + Adjusted SHA-256) សម្រាប់ Edge-TTS
///
/// ផ្អែកតាម Algorithm ផ្លូវការរបស់ `rany2/edge-tts` (`drm.py` v2) ដើម្បីប្រើសំឡេង
/// **ពិសិដ្ឋ (`km-KH-PisethNeural`)** និង **ស្រីម៉ុម (`km-KH-SreymomNeural`)**
/// ដោយ **ឥតគិតថ្លៃ និងគ្មាន API Key**។
class EdgeDrmV2 {
  const EdgeDrmV2._();

  static const String trustedClientToken = '6A5AA1D4EAFF4E9FB37E23D68491D6F4';
  static const String chromiumFullVersion = '143.0.3650.75';
  static const String chromiumMajorVersion = '143';
  static const String secMsGecVersion = '2-$chromiumFullVersion';

  static const int _winEpoch = 11644473600;
  static const int _u32 = 0xFFFFFFFF;

  static double clockSkewSeconds = 0.0;

  static const List<int> _sha256Initial = <int>[
    0x6A09E667,
    0xBB67AE85,
    0x3C6EF372,
    0xA54FF53A,
    0x510E527F,
    0x9B05688C,
    0x1F83D9AB,
    0x5BE0CD19,
  ];

  static const List<int> _sha256State = <int>[
    0xFD9FBEA2,
    0x91243CE7,
    0xBE499094,
    0xCD2E1E0A,
    0x6C006F49,
    0x04BD35AB,
    0xFEB0A7E4,
    0x03EFFBD2,
  ];

  static const List<int> _sha256Schedule = <int>[
    0xEB24BF9E,
    0x1558691F,
    0xA0C09EE2,
    0x0CFA32BA,
    0xA622EE8C,
    0xD1DD9491,
    0xC0DD25A0,
    0xF9E70AB6,
    0xF0C31573,
    0x7058CE4E,
    0x7188E606,
    0x00E5AB33,
    0xD258B060,
    0x72766564,
  ];

  static const List<int> _sha256RoundConstants = <int>[
    0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5,
    0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
    0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3,
    0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
    0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC,
    0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
    0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7,
    0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
    0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13,
    0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
    0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3,
    0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
    0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5,
    0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
    0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208,
    0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
  ];

  static const int _sha256Adjustment = 0xC9DC06A7;
  static const int _sha256Sigma0Adjustment = 0x059C0B80;
  static const int _sha256Sigma1Adjustment = 0x000B92C0;

  static const List<(int, int)> _cs64Coefficients = <(int, int)>[
    (0xE82E91B1, 0xB32700D0),
    (0x44DE24C6, 0x88DFF51D),
    (0x3BEB65BC, 0x29514038),
    (0xC89C5933, 0xB328CBDF),
    (0x8D1EC211, 0xD405B4D5),
    (0x314EF5D5, 0x26E55F3C),
    (0xE92491B1, 0x607801C6),
    (0xF0A5B9D5, 0x82B2C1FB),
    (0x06064CF3, 0xFA51A3DA),
    (0xDA79FA60, 0x207CC464),
    (0xBED20560, 0x3C3C74F3),
    (0x89F9C9F8, 0xD2D14B61),
    (0x35FA38C6, 0xBB04A2C1),
    (0xCB49E3C6, 0xC5626167),
  ];

  static const int _cs64Factor = 0x82893933;
  static const int _cs64Adjustment0 = 0xF2F90B1A;
  static const int _cs64Adjustment1 = 0x0B1A0000;

  static int _mul32(int a, int b) {
    final int ua = a & _u32;
    final int ub = b & _u32;
    final int low = (ua & 0xFFFF) * ub;
    final int high = (((ua >>> 16) * ub) & 0xFFFF) << 16;
    return (low + high) & _u32;
  }

  static int _rotr32(int value, int n) {
    final int v = value & _u32;
    return ((v >>> n) | ((v << (32 - n)) & _u32)) & _u32;
  }

  static int _rol16(int value) {
    final int v = value & _u32;
    return (((v << 16) | (v >>> 16)) & _u32);
  }

  static int _sigma0(int value) {
    final int v = value & _u32;
    return (_rotr32(v, 7) ^ _rotr32(v, 18) ^ (v >>> 3)) & _u32;
  }

  static int _sigma1(int value) {
    final int v = value & _u32;
    return (_rotr32(v, 17) ^ _rotr32(v, 19) ^ (v >>> 10)) & _u32;
  }

  static List<int> _sha256Rounds(
    List<int> state,
    List<int> words, {
    int firstRound = 0,
  }) {
    int a = state[0];
    int b = state[1];
    int c = state[2];
    int d = state[3];
    int e = state[4];
    int f = state[5];
    int g = state[6];
    int h = state[7];

    for (int index = firstRound; index < 64; index++) {
      final int rc = (firstRound == 14 && index == 14)
          ? _sha256Adjustment
          : _sha256RoundConstants[index];
      final int s1 = _rotr32(e, 6) ^ _rotr32(e, 11) ^ _rotr32(e, 25);
      final int ch = (g ^ (e & (f ^ g))) & _u32;
      final int t1 = (h + s1 + ch + rc + words[index]) & _u32;
      final int s0 = _rotr32(a, 2) ^ _rotr32(a, 13) ^ _rotr32(a, 22);
      final int maj = ((a & b) | (c & (a | b))) & _u32;
      final int t2 = (s0 + maj) & _u32;

      h = g;
      g = f;
      f = e;
      e = (d + t1) & _u32;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & _u32;
    }
    return <int>[a, b, c, d, e, f, g, h];
  }

  static void _expandSha256Schedule(List<int> words, {int firstWord = 16}) {
    for (int index = firstWord; index < 64; index++) {
      final int s1 = _sigma1(words[index - 2]);
      final int s0 = _sigma0(words[index - 15]);
      words.add((s1 + words[index - 7] + s0 + words[index - 16]) & _u32);
    }
  }

  static List<int> _sha256Init(Uint8List first7Bytes) {
    final List<int> words = List<int>.filled(14, 0, growable: true);
    words.add(
      (first7Bytes[0] << 16) | (first7Bytes[1] << 8) | first7Bytes[2],
    );
    words.add(
      (first7Bytes[3] << 24) |
          (first7Bytes[4] << 16) |
          (first7Bytes[5] << 8) |
          first7Bytes[6],
    );

    for (int index = 16; index < 30; index++) {
      int value = _sha256Schedule[index - 16];
      if (index - 2 >= 14) {
        value += (index == 16)
            ? (_sigma1(words[index - 2]) ^ _sha256Sigma1Adjustment)
            : _sigma1(words[index - 2]);
      }
      if (index - 7 >= 14) {
        value += words[index - 7];
      }
      if (index - 15 >= 14) {
        value += (index == 29)
            ? (_sigma0(words[index - 15]) ^ _sha256Sigma0Adjustment)
            : _sigma0(words[index - 15]);
      }
      words.add(value & _u32);
    }

    words.add(
      (_sigma1(words[28]) +
              words[23] +
              _sigma0(words[15]) +
              words[14] +
              _sha256Adjustment -
              _sha256RoundConstants[14]) &
          _u32,
    );
    _expandSha256Schedule(words, firstWord: 31);
    final List<int> working =
        _sha256Rounds(_sha256State, words, firstRound: 14);
    return List<int>.generate(
      8,
      (int i) => (_sha256Initial[i] + working[i]) & _u32,
    );
  }

  static Uint8List _sha256Digest(Uint8List data) {
    final int totalLen = 57 + data.length;
    final int padZeros = (55 - totalLen) % 64;
    final int tailLen = data.length - 7;
    final int paddedLen = tailLen + 1 + padZeros + 8;
    final Uint8List padded = Uint8List(paddedLen);
    padded.setRange(0, tailLen, data, 7);
    padded[tailLen] = 0x80;
    final ByteData lenView = ByteData.sublistView(padded, paddedLen - 8);
    lenView.setUint64(0, totalLen * 8, Endian.big);

    List<int> state = _sha256Init(Uint8List.sublistView(data, 0, 7));
    final ByteData view = ByteData.sublistView(padded);
    for (int offset = 0; offset < padded.length; offset += 64) {
      final List<int> words = List<int>.generate(
        16,
        (int i) => view.getUint32(offset + i * 4, Endian.big),
        growable: true,
      );
      _expandSha256Schedule(words);
      final List<int> working = _sha256Rounds(state, words);
      for (int i = 0; i < 8; i++) {
        state[i] = (state[i] + working[i]) & _u32;
      }
    }

    final Uint8List out = Uint8List(32);
    final ByteData outView = ByteData.sublistView(out);
    for (int i = 0; i < 8; i++) {
      outView.setUint32(i * 4, state[i], Endian.big);
    }
    return out;
  }

  static (int, int) _cs64Digest(Uint8List data, Uint8List digest) {
    final ByteData digView = ByteData.sublistView(digest);
    final int keyA = digView.getUint32(0, Endian.little) | 1;
    final int keyB = digView.getUint32(4, Endian.little) | 1;

    final int factor0 = _mul32(keyA, _cs64Factor);
    final int factor1 = _mul32(keyB, _cs64Factor);

    final List<int> terms = <int>[];
    final List<int> offsets = <int>[];
    for (int i = 0; i < _cs64Coefficients.length; i++) {
      final (int coeff, int off) = _cs64Coefficients[i];
      terms.add(_mul32(coeff, (i % 2 == 0) ? factor0 : factor1));
      offsets.add(off & _u32);
    }

    // _words_le4_even(b'\x00' + data)
    final int zeroPrefixedLen = 1 + data.length;
    final int padMod4 = (-zeroPrefixedLen) % 4;
    final int paddedByteLen = zeroPrefixedLen + (padMod4 < 0 ? padMod4 + 4 : padMod4);
    final Uint8List leBytes = Uint8List(paddedByteLen);
    leBytes.setRange(1, 1 + data.length, data);
    final ByteData leView = ByteData.sublistView(leBytes);
    final List<int> words = List<int>.generate(
      paddedByteLen ~/ 4,
      (int i) => leView.getUint32(i * 4, Endian.little),
      growable: true,
    );
    if (words.length.isOdd) words.add(0);

    for (int index = 0; index < words.length; index++) {
      final int word = words[index];
      int term = _mul32(word, (index % 2 == 0) ? keyA : keyB);
      int offset = _mul32(
        _rol16(word),
        (index % 2 == 0) ? 0xEF0569FB : 0xC31713DB,
      );
      if (index == 0) {
        term = (term + _mul32(_cs64Adjustment0, factor0)) & _u32;
        offset = (offset + _cs64Adjustment1) & _u32;
      }
      terms.add(term);
      offsets.add(offset);
    }

    int swapAcc = 0;
    int swapLast = 0;
    int state = 0;
    int acc = 0;
    for (int index = 0; index < terms.length; index += 2) {
      final int x = terms[index];
      final int y = terms[index + 1];

      int t = _rol16((offsets[index] + x) & _u32);
      int q = _mul32(t, 0x76F50F34);
      swapAcc = (swapAcc + _mul32(_rol16(q), 0xC3EFEA97) + q) & _u32;

      t = _rol16((offsets[index + 1] + y) & _u32);
      q = _mul32(t, 0x1881CE3C);
      swapLast = (_mul32(_rol16(q), 0x35BD1EC9) + q) & _u32;
      swapAcc = (swapAcc + swapLast) & _u32;

      state = (_mul32(state, keyA) + x) & _u32;
      state = _mul32(_rol16(state), 0xCF98B111);
      state = _mul32(_rol16(state), 0x87085B9F);
      state = _mul32(_rol16(state), 0x12CEB96D);
      state = _mul32(_rol16(state), 0x257E1D83);
      acc = (acc + state) & _u32;

      t = (_mul32(state, keyB) + y) & _u32;
      t = _mul32(_rol16(t), 0xA27416F5);
      t = _mul32(_rol16(t), 0xD38396FF);
      state = _mul32(_rol16(_mul32(_rol16(t), 0x7C932B89)), 0xBFA49F69);
      acc = (acc + state) & _u32;
    }

    return ((swapLast ^ state) & _u32, (swapAcc ^ acc) & _u32);
  }

  /// បង្កើត Token `Sec-MS-GEC` v2 (`<CS64>-<SHA256>`)
  static String generateSecMsGec({double? unixTimestampSeconds}) {
    final double unixSec = unixTimestampSeconds ??
        (DateTime.now().toUtc().millisecondsSinceEpoch / 1000.0 +
            clockSkewSeconds);
    double ticks = unixSec + _winEpoch;
    ticks -= ticks % 300.0;
    final int ticksInt100ns = (ticks * 10000000.0).round();
    final Uint8List data =
        Uint8List.fromList(ascii.encode('$ticksInt100ns$trustedClientToken'));

    final Uint8List sha = _sha256Digest(data);
    final (int w0, int w1) = _cs64Digest(data, sha);
    final Uint8List cs64Bytes = Uint8List(8);
    ByteData.sublistView(cs64Bytes)
      ..setUint32(0, w0, Endian.little)
      ..setUint32(4, w1, Endian.little);

    return '${_toHexUpper(cs64Bytes)}-${_toHexUpper(sha)}';
  }

  static String generateMuid() {
    final math.Random rng = math.Random.secure();
    final Uint8List bytes =
        Uint8List.fromList(List<int>.generate(16, (_) => rng.nextInt(256)));
    return _toHexUpper(bytes);
  }

  static String _toHexUpper(Uint8List bytes) {
    final StringBuffer sb = StringBuffer();
    for (final int b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0').toUpperCase());
    }
    return sb.toString();
  }
}

/// សេវាកម្មបង្កើតសំឡេង **ពិសិដ្ឋ (`km-KH-PisethNeural`)** និង **ស្រីម៉ុម (`km-KH-SreymomNeural`)**
/// តាម Microsoft Edge Read Aloud WebSocket (ឥតគិតថ្លៃ មិនប្រើ API Key, ប្រើតាម 4G/Wi-Fi)
class EdgeTtsService {
  static const String maleVoice = 'km-KH-PisethNeural';
  static const String femaleVoice = 'km-KH-SreymomNeural';

  static const String edgeUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/${EdgeDrmV2.chromiumMajorVersion}.0.0.0 '
      'Safari/537.36 Edg/${EdgeDrmV2.chromiumMajorVersion}.0.0.0';

  final math.Random _rng = math.Random.secure();
  String? _lastError;

  /// កំហុសចុងក្រោយប្រសិនបើការភ្ជាប់ Edge-TTS បរាជ័យ
  String? get lastError => _lastError;

  /// បង្កើត [HttpClient] ដែលលុប `Dart/...` User-Agent និង `Accept-Encoding` លំនាំដើមចោល
  /// (ព្រោះ Microsoft Edge-TTS បដិសេធ `HTTP 403` បើ `User-Agent` មានពាក្យ `Dart/`)
  static HttpClient createCleanHttpClient({
    Duration timeout = const Duration(seconds: 12),
  }) {
    return HttpClient()
      ..connectionTimeout = timeout
      ..userAgent = null
      ..autoUncompress = false;
  }

  /// បើក WebSocket ជាមួយ Header ស្អាត (គ្មាន `Dart/` User-Agent លាយឡំ)
  static Future<WebSocket> openWebSocket({
    required String url,
    required String muid,
    required HttpClient client,
  }) {
    final Map<String, dynamic> headers = <String, dynamic>{
      'Pragma': 'no-cache',
      'Cache-Control': 'no-cache',
      'Origin': 'chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold',
      'User-Agent': edgeUserAgent,
      'Accept-Language': 'en-US,en;q=0.9',
      'Cookie': 'muid=$muid;',
    };
    return WebSocket.connect(url, headers: headers, customClient: client)
        .timeout(const Duration(seconds: 12));
  }

  /// បម្លែងអត្ថបទខ្មែរទៅជា `.mp3` ដោយប្រើសំឡេង Piseth ឬ Sreymom
  /// — ត្រឡប់ `false` បើដាច់អ៊ីនធឺណិត ឬ Server រអាក់រអួល
  Future<bool> synthesizeToMp3({
    required String text,
    required String voiceName,
    required String outputMp3Path,
    int ratePercent = 0,
  }) async {
    _lastError = null;
    final String cleaned = _sanitizeText(text);
    if (cleaned.isEmpty) return false;

    for (int attempt = 0; attempt < 3; attempt++) {
      try {
        final bool ok = await _runSingleSynthesis(
          text: cleaned,
          voiceName: voiceName,
          outputMp3Path: outputMp3Path,
          ratePercent: ratePercent,
        );
        if (ok) {
          _lastError = null;
          return true;
        }
      } catch (e) {
        _lastError = e.toString();
        if (attempt == 0) {
          await _syncClockSkewOnce();
        }
        await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
      }
    }
    return false;
  }

  Future<bool> _runSingleSynthesis({
    required String text,
    required String voiceName,
    required String outputMp3Path,
    required int ratePercent,
  }) async {
    final String connId = _randomHex32();
    final String reqId = _randomHex32();
    final String gec = EdgeDrmV2.generateSecMsGec();
    final String muid = EdgeDrmV2.generateMuid();

    final String url =
        'wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1'
        '?TrustedClientToken=${EdgeDrmV2.trustedClientToken}'
        '&Sec-MS-GEC=$gec'
        '&Sec-MS-GEC-Version=${EdgeDrmV2.secMsGecVersion}'
        '&ConnectionId=$connId';

    final HttpClient httpClient = createCleanHttpClient();
    WebSocket? ws;
    StreamSubscription<dynamic>? sub;

    try {
      ws = await openWebSocket(url: url, muid: muid, client: httpClient);

      final BytesBuilder mp3Buffer = BytesBuilder(copy: false);
      final Completer<bool> done = Completer<bool>();

      sub = ws.listen(
        (dynamic message) {
          if (message is String) {
            if (message.contains('Path:turn.end')) {
              if (!done.isCompleted) done.complete(true);
            }
          } else if (message is List<int>) {
            if (message.length > 2) {
              final int headerLen =
                  ((message[0] & 0xFF) << 8) | (message[1] & 0xFF);
              final int payloadStart = 2 + headerLen;
              if (payloadStart <= message.length) {
                final String hdr = ascii.decode(
                  message.sublist(2, payloadStart),
                  allowInvalid: true,
                );
                if (hdr.contains('Path:audio') &&
                    payloadStart < message.length) {
                  mp3Buffer.add(message.sublist(payloadStart));
                }
              }
            }
          }
        },
        onError: (Object err) {
          _lastError = err.toString();
          if (!done.isCompleted) done.complete(false);
        },
        onDone: () {
          if (!done.isCompleted) done.complete(mp3Buffer.length > 100);
        },
        cancelOnError: true,
      );

      final String ts = _jsUtcTimestamp();
      ws.add(
        'X-Timestamp:$ts\r\n'
        'Content-Type:application/json; charset=utf-8\r\n'
        'Path:speech.config\r\n\r\n'
        '{"context":{"synthesis":{"audio":{"metadataoptions":{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}\r\n',
      );

      final String rateStr =
          ratePercent >= 0 ? '+$ratePercent%' : '$ratePercent%';
      final String escaped = _escapeXml(text);
      final String ssml =
          "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='en-US'>"
          "<voice name='$voiceName'>"
          "<prosody pitch='+0Hz' rate='$rateStr' volume='+0%'>"
          '$escaped'
          '</prosody>'
          '</voice>'
          '</speak>';

      ws.add(
        'X-RequestId:$reqId\r\n'
        'Content-Type:application/ssml+xml\r\n'
        'X-Timestamp:${ts}Z\r\n'
        'Path:ssml\r\n\r\n'
        '$ssml',
      );

      final bool ok = await done.future.timeout(
        const Duration(seconds: 22),
        onTimeout: () {
          _lastError ??= 'Timed out waiting for Edge-TTS audio stream.';
          return false;
        },
      );
      final Uint8List audioBytes = mp3Buffer.toBytes();
      if (!ok || audioBytes.length <= 100) {
        _lastError ??=
            'Edge-TTS returned empty audio (${audioBytes.length} bytes, closeCode=${ws.closeCode}).';
        return false;
      }

      final File outFile = File(outputMp3Path);
      await outFile.writeAsBytes(audioBytes, flush: true);
      final bool valid = await outFile.exists() && await outFile.length() > 100;
      return valid;
    } finally {
      await sub?.cancel();
      await ws?.close();
      httpClient.close(force: true);
    }
  }

  Future<void> _syncClockSkewOnce() async {
    final HttpClient client = createCleanHttpClient(
      timeout: const Duration(seconds: 5),
    );
    try {
      final HttpClientRequest req = await client.getUrl(
        Uri.parse(
          'https://speech.platform.bing.com/consumer/speech/synthesize/readaloud/voices/list'
          '?trustedclienttoken=${EdgeDrmV2.trustedClientToken}',
        ),
      );
      req.headers.set(HttpHeaders.userAgentHeader, edgeUserAgent);
      final HttpClientResponse resp = await req.close();
      final String? dateStr = resp.headers.value(HttpHeaders.dateHeader);
      if (dateStr != null) {
        final DateTime serverUtc = HttpDate.parse(dateStr).toUtc();
        final double serverSec = serverUtc.millisecondsSinceEpoch / 1000.0;
        final double localSec =
            DateTime.now().toUtc().millisecondsSinceEpoch / 1000.0;
        EdgeDrmV2.clockSkewSeconds = serverSec - localSec;
      }
      await resp.drain<void>();
    } catch (_) {
      // មិនអីទេ បើគ្មានអ៊ីនធឺណិត នឹងបង្ហាញសារជូនដំណឹងតាម lastError
    } finally {
      client.close(force: true);
    }
  }

  String _sanitizeText(String text) {
    final StringBuffer out = StringBuffer();
    for (final int code in text.runes) {
      if ((code >= 0x00 && code <= 0x08) ||
          (code == 0x0B || code == 0x0C) ||
          (code >= 0x0E && code <= 0x1F)) {
        out.write(' ');
      } else {
        out.writeCharCode(code);
      }
    }
    return out.toString().trim();
  }

  String _escapeXml(String raw) {
    return raw
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  String _randomHex32() {
    final Uint8List bytes =
        Uint8List.fromList(List<int>.generate(16, (_) => _rng.nextInt(256)));
    return EdgeDrmV2._toHexUpper(bytes).toLowerCase();
  }

  String _jsUtcTimestamp() {
    final DateTime now = DateTime.now().toUtc();
    const List<String> days = <String>[
      'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'
    ];
    const List<String> months = <String>[
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final String d = days[now.weekday - 1];
    final String m = months[now.month - 1];
    final String day = now.day.toString().padLeft(2, '0');
    final String hh = now.hour.toString().padLeft(2, '0');
    final String mm = now.minute.toString().padLeft(2, '0');
    final String ss = now.second.toString().padLeft(2, '0');
    return '$d $m $day ${now.year} $hh:$mm:$ss GMT+0000 (Coordinated Universal Time)';
  }
}
