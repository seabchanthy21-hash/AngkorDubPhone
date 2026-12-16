import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/voice_profile.dart';

/// ឧបករណ៍វិភាគសំឡេងមនុស្ស ១០០% Offline (មិនប្រើ AI Model បន្ថែម មិនស៊ី RAM)
///
/// ដំណើរការលើសំឡេងដើម 16kHz Mono PCM WAV (`speech_16k.wav`) តាមប្រយោគនីមួយៗ៖
/// ១. គណនាកម្រិតសំឡេង Root-Mean-Square (RMS) ដើម្បីរំលងភាពស្ងាត់
/// ២. គណនាប្រេកង់មូលដ្ឋាន (F0 / Pitch) ដោយ Autocorrelation (ចន្លោះ 75Hz - 420Hz)
/// ៣. គណនា Zero-Crossing Rate (ZCR) និង Energy Cadence (ដើម្បីបែងចែក មនុស្សចាស់ vs ជំទង់/ក្មេង)
/// ៤. ផ្គូផ្គងទៅនឹងតួអង្គខ្មែរទាំង ៦ ប្រភេទដោយស្វ័យប្រវត្តិ៖
///    - ក្មេងប្រុស / ក្មេងស្រី (F0 ខ្ពស់ > 250 Hz)
///    - ជំទង់ប្រុស / ជំទង់ស្រី (F0 កណ្ដាល & សំឡេងភ្លឺច្បាស់)
///    - មនុស្សចាស់ប្រុស / មនុស្សចាស់ស្រី (F0 ទាបជាងមុន & សំឡេងធ្ងន់/យឺត)
class AutoVoiceDetector {
  static const int sampleRate = 16000;
  static const int wavHeaderBytes = 44;

  /// អានតែផ្នែក `[startMs, endMs]` ពី File `speech_16k.wav` ដោយមិន Load File ទាំងមូលចូល RAM
  Future<VoiceProfile> detectFromWavSegment({
    required String wavPath,
    required int startMs,
    required int endMs,
    required VoiceProfile fallbackProfile,
  }) async {
    final File file = File(wavPath);
    if (!await file.exists()) return fallbackProfile;

    final int fileLength = await file.length();
    if (fileLength <= wavHeaderBytes + 640) return fallbackProfile;

    final int bytesPerMs = (sampleRate * 2) ~/ 1000; // 32 bytes/ms for 16kHz 16-bit mono
    final int byteStart =
        (wavHeaderBytes + startMs * bytesPerMs).clamp(wavHeaderBytes, fileLength);
    final int byteEnd =
        (wavHeaderBytes + endMs * bytesPerMs).clamp(byteStart, fileLength);

    // តម្រឹមឱ្យចំគូ 2 bytes (16-bit sample)
    final int alignedStart = byteStart - (byteStart % 2);
    final int alignedEnd = byteEnd - (byteEnd % 2);
    final int byteCount = alignedEnd - alignedStart;
    if (byteCount < 3200) {
      // ខ្លីជាង 100ms មិនគ្រប់គ្រាន់សម្រាប់វិភាគទេ -> ប្រើសំឡេងដើមដែលអ្នកប្រើរើស
      return fallbackProfile;
    }

    // កំណត់វិភាគអតិបរមា ៦ វិនាទីដំបូងនៃប្រយោគ ដើម្បីល្បឿនលឿន < 2ms
    final int cappedBytes = math.min(byteCount, sampleRate * 2 * 6);
    final RandomAccessFile raf = await file.open(mode: FileMode.read);
    try {
      await raf.setPosition(alignedStart);
      final Uint8List rawBytes = await raf.read(cappedBytes);
      final ByteData bd = ByteData.sublistView(rawBytes);
      final int sampleCount = rawBytes.length ~/ 2;
      final Int16List samples = Int16List(sampleCount);
      for (int i = 0; i < sampleCount; i++) {
        samples[i] = bd.getInt16(i * 2, Endian.little);
      }
      return detectFromPcmSamples(
        samples: samples,
        fallbackProfile: fallbackProfile,
      );
    } finally {
      await raf.close();
    }
  }

  /// វិភាគ Pitch (F0), ZCR និង Speech Energy លើ Int16 PCM (16kHz) ដើម្បីចាប់ភេទ និងវ័យ
  VoiceProfile detectFromPcmSamples({
    required Int16List samples,
    required VoiceProfile fallbackProfile,
  }) {
    if (samples.length < 1600) return fallbackProfile; // < 0.1s

    const int frameSize = 480; // 30ms @ 16kHz
    const int hopSize = 240; // 15ms hop
    const int minLag = 38; // ~421 Hz (ក្មេងតូច)
    const int maxLag = 213; // ~75 Hz (មនុស្សចាស់ប្រុស)

    final List<double> voicedF0s = <double>[];
    final List<double> voicedZcrs = <double>[];
    int activeFrames = 0;
    int totalFrames = 0;

    for (int start = 0; start + frameSize <= samples.length; start += hopSize) {
      totalFrames++;

      // ១. គណនា RMS ដើម្បីពិនិត្យថា Frame នេះមានសំឡេងនិយាយ (មិនមែនស្ងាត់)
      double sumSq = 0.0;
      int zeroCrossings = 0;
      double prev = samples[start] / 32768.0;

      for (int i = 0; i < frameSize; i++) {
        final double x = samples[start + i] / 32768.0;
        sumSq += x * x;
        if (i > 0 && ((x >= 0 && prev < 0) || (x < 0 && prev >= 0))) {
          zeroCrossings++;
        }
        prev = x;
      }

      final double rms = math.sqrt(sumSq / frameSize);
      if (rms < 0.015) continue; // ភាពស្ងាត់ ឬ Noise តិចតួច
      activeFrames++;

      // ២. Normalized Autocorrelation ដើម្បីរក Fundamental Frequency (F0)
      // ជ្រើស Peak ដំបូងគេដែល >= 0.88 * globalMaxCorr ដើម្បីការពារ Octave-down error (ឧ. 330Hz ភាន់ទៅ 165Hz)
      final List<double> corrs = List<double>.filled(maxLag + 1, 0.0);
      double globalMaxCorr = 0.0;

      for (int lag = minLag; lag <= maxLag; lag++) {
        double num = 0.0;
        double den1 = 0.0;
        double den2 = 0.0;
        final int limit = frameSize - lag;
        for (int i = 0; i < limit; i++) {
          final double a = samples[start + i] / 32768.0;
          final double b = samples[start + i + lag] / 32768.0;
          num += a * b;
          den1 += a * a;
          den2 += b * b;
        }
        final double denom = math.sqrt(den1 * den2);
        if (denom <= 1e-9) continue;
        final double corr = num / denom;
        corrs[lag] = corr;
        if (corr > globalMaxCorr) {
          globalMaxCorr = corr;
        }
      }

      if (globalMaxCorr < 0.48) continue;

      final double threshold = math.max(0.48, globalMaxCorr * 0.88);
      int bestLag = 0;
      for (int lag = minLag + 1; lag < maxLag; lag++) {
        if (corrs[lag] >= threshold &&
            corrs[lag] >= corrs[lag - 1] &&
            corrs[lag] >= corrs[lag + 1]) {
          bestLag = lag;
          break;
        }
      }
      if (bestLag == 0) {
        bestLag = minLag;
        for (int lag = minLag + 1; lag <= maxLag; lag++) {
          if (corrs[lag] > corrs[bestLag]) bestLag = lag;
        }
      }

      if (bestLag > 0) {
        final double f0 = sampleRate / bestLag;
        voicedF0s.add(f0);
        voicedZcrs.add(zeroCrossings / frameSize);
      }
    }

    if (voicedF0s.length < 3) {
      return fallbackProfile;
    }

    voicedF0s.sort();
    voicedZcrs.sort();
    final double medianF0 = voicedF0s[voicedF0s.length ~/ 2];
    final double medianZcr = voicedZcrs[voicedZcrs.length ~/ 2];
    final double speechDensity =
        totalFrames > 0 ? activeFrames / totalFrames : 0.7;

    return _classifyByAcoustics(
      medianF0: medianF0,
      medianZcr: medianZcr,
      speechDensity: speechDensity,
    );
  }

  /// ចាត់ថ្នាក់សំឡេងទៅជាតួអង្គខ្មែរទាំង ៦ ប្រភេទតាម Pitch (F0), Brightness (ZCR) និងល្បឿននិយាយ
  VoiceProfile _classifyByAcoustics({
    required double medianF0,
    required double medianZcr,
    required double speechDensity,
  }) {
    // VoiceProfile.presets index:
    // 0: Child Boy, 1: Child Girl, 2: Teen/Young Male,
    // 3: Teen/Young Female, 4: Elderly Male, 5: Elderly Female

    // ១. សំឡេងក្មេង (> 252 Hz)
    if (medianF0 >= 252.0) {
      // ក្មេងស្រីជាទូទៅ Pitch ខ្ពស់ជាង (~292 Hz+) ឬសំឡេងស្រួចភ្លឺជាង
      if (medianF0 >= 292.0 || (medianF0 >= 270.0 && medianZcr >= 0.14)) {
        return VoiceProfile.presets[1]; // Child Girl (ក្មេងស្រី)
      }
      return VoiceProfile.presets[0]; // Child Boy (ក្មេងប្រុស)
    }

    // ២. សំឡេងស្រីពេញវ័យ ឬមនុស្សចាស់ស្រី (165 Hz - 252 Hz)
    if (medianF0 >= 165.0) {
      // មនុស្សចាស់ស្រី៖ Pitch ទាបជាង (165-192Hz) និងសំឡេងទន់/យឺតជាង (ZCR ទាប ឬ speechDensity ទាប)
      if (medianF0 < 188.0 && (medianZcr < 0.095 || speechDensity < 0.62)) {
        return VoiceProfile.presets[5]; // Elderly Female (មនុស្សចាស់ស្រី)
      }
      return VoiceProfile.presets[3]; // Teen / Young Female (ជំទង់ស្រី)
    }

    // ៣. សំឡេងប្រុសពេញវ័យ ឬមនុស្សចាស់ប្រុស (< 165 Hz)
    // មនុស្សចាស់ប្រុស៖ Pitch ធ្ងន់ទាប (< 118 Hz) ឬ (118-132 Hz ជាមួយសំឡេងទន់/យឺត)
    if (medianF0 < 118.0 ||
        (medianF0 < 132.0 && (medianZcr < 0.075 || speechDensity < 0.62))) {
      return VoiceProfile.presets[4]; // Elderly Male (មនុស្សចាស់ប្រុស)
    }

    return VoiceProfile.presets[2]; // Teen / Young Male (ជំទង់ប្រុស)
  }
}
