import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// ព័ត៌មានវឌ្ឍនភាពពេលទាញយក Model AI តាម 4G/5G ឬ Wi-Fi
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

/// ព័ត៌មានឯកសារ Model មួយដែលត្រូវទាញយកពី Hugging Face
class RemoteModelFile {
  const RemoteModelFile({
    required this.url,
    required this.fileName,
    required this.approxBytes,
    this.minValidBytes = 256,
  });

  final String url;
  final String fileName;
  final int approxBytes;
  final int minValidBytes;
}

/// ឧបករណ៍ទាញយក Model AI រួមតាម Dart `HttpClient` (ដំណើរការទាំង **4G/5G និង Wi-Fi**)
///
/// ប្រើឯកសារ `.part` បណ្ដោះអាសន្ន និងផ្ទៀងផ្ទាត់ `Content-Length` ការពារ File ខូចពេលដាច់អ៊ីនធឺណិត។
class HttpModelDownloader {
  const HttpModelDownloader._();

  static Future<bool> areAllFilesReady(
    Directory dir,
    List<RemoteModelFile> files,
  ) async {
    if (!await dir.exists()) return false;
    for (final RemoteModelFile item in files) {
      final File f = File(p.join(dir.path, item.fileName));
      if (!await f.exists() || await f.length() < item.minValidBytes) {
        return false;
      }
    }
    return true;
  }

  static Future<int> totalDownloadedBytes(
    Directory dir,
    List<RemoteModelFile> files,
  ) async {
    if (!await dir.exists()) return 0;
    int total = 0;
    for (final RemoteModelFile item in files) {
      final File f = File(p.join(dir.path, item.fileName));
      if (await f.exists()) {
        total += await f.length();
      }
    }
    return total;
  }

  static Future<void> downloadMissingFiles({
    required Directory targetDir,
    required List<RemoteModelFile> files,
    void Function(ModelDownloadProgress progress)? onProgress,
  }) async {
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);

    try {
      int completedBytesBeforeCurrent = 0;
      final Map<String, int> existingSizes = <String, int>{};
      int totalTargetBytes = 0;

      for (final RemoteModelFile item in files) {
        final File f = File(p.join(targetDir.path, item.fileName));
        if (await f.exists() && await f.length() >= item.minValidBytes) {
          final int len = await f.length();
          existingSizes[item.fileName] = len;
          completedBytesBeforeCurrent += len;
          totalTargetBytes += len;
        } else {
          totalTargetBytes += item.approxBytes;
        }
      }

      if (existingSizes.length == files.length) {
        onProgress?.call(
          ModelDownloadProgress(
            downloadedBytes: totalTargetBytes,
            totalBytes: totalTargetBytes,
            currentFileName: 'Ready',
          ),
        );
        return;
      }

      for (final RemoteModelFile item in files) {
        if (existingSizes.containsKey(item.fileName)) continue;

        final File destFile = File(p.join(targetDir.path, item.fileName));
        final File partFile = File('${destFile.path}.part');
        if (await partFile.exists()) {
          await partFile.delete();
        }

        final Uri url = Uri.parse(item.url);
        final HttpClientRequest request = await client.getUrl(url);
        request.followRedirects = true;
        final HttpClientResponse response = await request.close();

        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException(
            'HTTP ${response.statusCode} downloading ${item.fileName}',
            uri: url,
          );
        }

        final int contentLen = response.contentLength;
        if (contentLen > 0) {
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
                  currentFileName: item.fileName,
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
            'Incomplete download for ${item.fileName} ($fileReceived/$contentLen bytes)',
            uri: url,
          );
        }

        await partFile.rename(destFile.path);
        completedBytesBeforeCurrent += fileReceived;
        onProgress?.call(
          ModelDownloadProgress(
            downloadedBytes: completedBytesBeforeCurrent,
            totalBytes: totalTargetBytes,
            currentFileName: item.fileName,
          ),
        );
      }
    } finally {
      client.close(force: true);
    }
  }

  /// សរសេរ Float32 Mono Samples ទៅជា File `.wav` 16-bit PCM ស្ដង់ដារ (44-byte WAV header)
  static Future<bool> writeMono16BitWav({
    required String outputPath,
    required List<double> floatSamples,
    required int sampleRate,
  }) async {
    if (floatSamples.isEmpty || sampleRate <= 0) return false;

    double peak = 0.0;
    for (final double s in floatSamples) {
      final double abs = s.abs();
      if (abs > peak) peak = abs;
    }
    final double scale = peak > 0.99 ? (0.95 / peak) : 1.0;

    final int dataBytes = floatSamples.length * 2;
    final ByteData header = ByteData(44);
    // RIFF chunk
    header.setUint32(0, 0x52494646, Endian.big); // "RIFF"
    header.setUint32(4, 36 + dataBytes, Endian.little);
    header.setUint32(8, 0x57415645, Endian.big); // "WAVE"
    // fmt subchunk
    header.setUint32(12, 0x666d7420, Endian.big); // "fmt "
    header.setUint32(16, 16, Endian.little); // PCM
    header.setUint16(20, 1, Endian.little); // AudioFormat = 1
    header.setUint16(22, 1, Endian.little); // Channels = 1 (Mono)
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, sampleRate * 2, Endian.little); // ByteRate
    header.setUint16(32, 2, Endian.little); // BlockAlign
    header.setUint16(34, 16, Endian.little); // BitsPerSample
    // data subchunk
    header.setUint32(36, 0x64617461, Endian.big); // "data"
    header.setUint32(40, dataBytes, Endian.little);

    final Uint8List pcmBytes = Uint8List(44 + dataBytes);
    pcmBytes.setRange(0, 44, header.buffer.asUint8List());
    final ByteData pcmView = ByteData.sublistView(pcmBytes, 44);
    for (int i = 0; i < floatSamples.length; i++) {
      final int sample16 =
          (floatSamples[i] * scale * 32767.0).round().clamp(-32768, 32767);
      pcmView.setInt16(i * 2, sample16, Endian.little);
    }

    final File file = File(outputPath);
    await file.writeAsBytes(pcmBytes, flush: true);
    return await file.exists() && await file.length() > 100;
  }
}
