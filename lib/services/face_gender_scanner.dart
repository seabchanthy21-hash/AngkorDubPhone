import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'http_model_downloader.dart';

/// ភេទតួអង្គដែលរកឃើញពីផ្ទៃមុខក្នុង Frame វីដេអូ
enum FaceGender { male, female }

/// លទ្ធផលប្រអប់មុខដែល Detect បានពី SCRFD (`det_10g.onnx`)
class DetectedFaceBox {
  const DetectedFaceBox({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    required this.score,
  });

  final double x1;
  final double y1;
  final double x2;
  final double y2;
  final double score;

  double get width => math.max(0.0, x2 - x1);
  double get height => math.max(0.0, y2 - y1);
  double get area => width * height;
}

/// លទ្ធផល Scan មុខតួអង្គសម្រាប់ប្រយោគមួយក្នុងវីដេអូ
class FaceScanResult {
  const FaceScanResult({
    required this.faceCount,
    this.dominantGender,
    this.confidence = 0.0,
    this.isUnambiguousDominant = false,
  });

  final int faceCount;
  final FaceGender? dominantGender;
  final double confidence;

  /// `true` លុះត្រាតែមានមុខតែ ១ នាក់ ឬមានមុខ Foreground ធំដាច់គេច្បាស់ (>= 2.4x ផ្ទៃមុខផ្សេង)
  final bool isUnambiguousDominant;
}

/// ម៉ាស៊ីន Scan មុខ និងភេទតួអង្គ ១០០% Offline (`det_10g.onnx` + `genderage.onnx`)
///
/// ដំណើរការតាម `flutter_onnxruntime` និង `dart:ui` Codec (មិនបន្ថែម Native iOS Plugin ថ្មីទេ)៖
/// 1. ទទួល JPEG Frame ១ សន្លឹកកណ្ដាលឃ្លា ➔ Resize/Letterbox ទៅ `640×640` RGB `(px - 127.5) / 128.0`
/// 2. រកមុខទាំងអស់ក្នុង Frame ដោយ `det_10g.onnx` (SCRFD) + NMS
/// 3. ប្រសិនបើមានមុខ ១ ច្បាស់ (ឬមុខ Foreground ធំដាច់គេ) ➔ Crop `1.5×` ទំហំ `96×96` RGB `[0..255]`
/// 4. ទាយភេទដោយ `genderage.onnx` (`fc1[0]` = Female, `fc1[1]` = Male)
class FaceGenderScanner {
  static const String _repoBaseUrl =
      'https://huggingface.co/lithiumice/insightface/resolve/main/models/buffalo_l';

  static const int _detInputSize = 640;
  static const int _genderInputSize = 96;

  static const List<RemoteModelFile> _requiredFiles = <RemoteModelFile>[
    RemoteModelFile(
      url: '$_repoBaseUrl/det_10g.onnx',
      fileName: 'det_10g.onnx',
      approxBytes: 16930000,
      minValidBytes: 1024 * 1024,
    ),
    RemoteModelFile(
      url: '$_repoBaseUrl/genderage.onnx',
      fileName: 'genderage.onnx',
      approxBytes: 1320000,
      minValidBytes: 100 * 1024,
    ),
  ];

  final OnnxRuntime _ort = OnnxRuntime();
  OrtSession? _detSession;
  OrtSession? _genderSession;

  Future<Directory> _getModelDir() async {
    final Directory supportDir = await getApplicationSupportDirectory();
    return Directory(p.join(supportDir.path, 'face_gender'));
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
    if (_detSession != null && _genderSession != null) return;
    final Directory dir = await _getModelDir();
    if (!await isModelDownloaded()) return;

    final OrtSessionOptions options = OrtSessionOptions(
      intraOpNumThreads: 2,
      interOpNumThreads: 1,
    );
    _detSession = await _ort.createSession(
      p.join(dir.path, 'det_10g.onnx'),
      options: options,
    );
    _genderSession = await _ort.createSession(
      p.join(dir.path, 'genderage.onnx'),
      options: options,
    );
  }

  /// វិភាគរកមុខ និងភេទតួអង្គពី File រូបភាព Frame នៃវីដេអូ (JPEG/PNG)
  Future<FaceScanResult> scanImageFile(String imagePath) async {
    final OrtSession? det = _detSession;
    final OrtSession? gen = _genderSession;
    if (det == null || gen == null) {
      return const FaceScanResult(faceCount: 0);
    }

    final File file = File(imagePath);
    if (!await file.exists()) return const FaceScanResult(faceCount: 0);

    ui.Image? image;
    try {
      final Uint8List bytes = await file.readAsBytes();
      final ui.Codec codec = await ui.instantiateImageCodec(bytes);
      final ui.FrameInfo frame = await codec.getNextFrame();
      image = frame.image;
      final ByteData? rgbaData =
          await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      codec.dispose();

      if (rgbaData == null || image.width <= 0 || image.height <= 0) {
        return const FaceScanResult(faceCount: 0);
      }

      final Uint8List rgba = rgbaData.buffer.asUint8List();
      final int imgW = image.width;
      final int imgH = image.height;

      // ១. Letterbox ទៅ 640×640 ហើយរត់ SCRFD Face Detection
      final double scale = math.min(
        _detInputSize / imgW,
        _detInputSize / imgH,
      );
      final int resizedW = (imgW * scale).round().clamp(1, _detInputSize);
      final int resizedH = (imgH * scale).round().clamp(1, _detInputSize);

      final Float32List detInput = _buildScrfdInputTensor(
        rgba: rgba,
        imgW: imgW,
        imgH: imgH,
        resizedW: resizedW,
        resizedH: resizedH,
      );

      final List<DetectedFaceBox> boxes = await _detectFaces(
        det: det,
        detInput: detInput,
        detScale: scale,
        origW: imgW,
        origH: imgH,
      );

      if (boxes.isEmpty) {
        return const FaceScanResult(faceCount: 0);
      }

      // ពិនិត្យថាតើមានមុខតែ ១ ឬមានមុខ Foreground ធំដាច់គេឬអត់
      boxes.sort((DetectedFaceBox a, DetectedFaceBox b) => b.area.compareTo(a.area));
      final bool isDominantSingle = boxes.length == 1 ||
          (boxes.length >= 2 &&
              boxes[0].area >= boxes[1].area * 2.4 &&
              boxes[0].score >= 0.58);

      if (!isDominantSingle) {
        // មានមុខ ២+ នាក់ប្រហាក់ប្រហែលគ្នា -> ឱ្យ Audio Pitch ជាអ្នកសម្រេចដើម្បីកុំឱ្យច្រឡំមុខអ្នកស្ដាប់
        return FaceScanResult(
          faceCount: boxes.length,
          isUnambiguousDominant: false,
        );
      }

      // ២. Crop 1.5x ជុំវិញមុខចម្បង -> 96×96 RGB [0..255] -> genderage.onnx
      final Float32List genderInput = _buildGenderInputTensor(
        rgba: rgba,
        imgW: imgW,
        imgH: imgH,
        box: boxes.first,
      );

      final ({FaceGender gender, double confidence})? genderResult =
          await _classifyGender(gen: gen, input: genderInput);
      if (genderResult == null) {
        return FaceScanResult(faceCount: boxes.length);
      }

      return FaceScanResult(
        faceCount: boxes.length,
        dominantGender: genderResult.gender,
        confidence: genderResult.confidence,
        isUnambiguousDominant: true,
      );
    } catch (_) {
      return const FaceScanResult(faceCount: 0);
    } finally {
      image?.dispose();
    }
  }

  Float32List _buildScrfdInputTensor({
    required Uint8List rgba,
    required int imgW,
    required int imgH,
    required int resizedW,
    required int resizedH,
  }) {
    const int planeSize = _detInputSize * _detInputSize;
    final Float32List tensor = Float32List(3 * planeSize);
    // ផ្ទៃ Padding ពណ៌ខ្មៅ 0 -> (0 - 127.5) / 128.0
    const double padVal = -127.5 / 128.0;
    tensor.fillRange(0, tensor.length, padVal);

    for (int y = 0; y < resizedH; y++) {
      final int srcY = ((y * imgH) ~/ resizedH).clamp(0, imgH - 1);
      final int dstRow = y * _detInputSize;
      final int srcRow = srcY * imgW;
      for (int x = 0; x < resizedW; x++) {
        final int srcX = ((x * imgW) ~/ resizedW).clamp(0, imgW - 1);
        final int rgbaIdx = (srcRow + srcX) * 4;
        final int outIdx = dstRow + x;
        // InsightFace SCRFD (swapRB=True): R, G, B ក្នុង NCHW
        tensor[outIdx] = (rgba[rgbaIdx] - 127.5) / 128.0;
        tensor[planeSize + outIdx] = (rgba[rgbaIdx + 1] - 127.5) / 128.0;
        tensor[2 * planeSize + outIdx] = (rgba[rgbaIdx + 2] - 127.5) / 128.0;
      }
    }
    return tensor;
  }

  Future<List<DetectedFaceBox>> _detectFaces({
    required OrtSession det,
    required Float32List detInput,
    required double detScale,
    required int origW,
    required int origH,
  }) async {
    OrtValue? inTensor;
    Map<String, OrtValue>? outputs;
    try {
      inTensor = await OrtValue.fromList(
        detInput,
        const <int>[1, 3, _detInputSize, _detInputSize],
      );
      final String inputName = det.inputNames.first;
      outputs = await det.run(<String, OrtValue>{inputName: inTensor});

      final List<String> names = det.outputNames;
      final List<List<double>> scoresPerStride = <List<double>>[];
      final List<List<double>> bboxesPerStride = <List<double>>[];

      // Outputs: [s8, s16, s32, b8, b16, b32, k8, k16, k32]
      for (int i = 0; i < 3; i++) {
        final List<dynamic> rawS = await outputs[names[i]]!.asFlattenedList();
        final List<dynamic> rawB =
            await outputs[names[i + 3]]!.asFlattenedList();
        scoresPerStride.add(
          rawS.map((dynamic v) => (v as num).toDouble()).toList(),
        );
        bboxesPerStride.add(
          rawB.map((dynamic v) => (v as num).toDouble()).toList(),
        );
      }

      return decodeScrfdDetections(
        scoresPerStride: scoresPerStride,
        bboxesPerStride: bboxesPerStride,
        inputSize: _detInputSize,
        detScale: detScale,
        origW: origW.toDouble(),
        origH: origH.toDouble(),
      );
    } finally {
      await inTensor?.dispose();
      if (outputs != null) {
        for (final OrtValue val in outputs.values) {
          await val.dispose();
        }
      }
    }
  }

  /// បម្លែង SCRFD Stride `[8, 16, 32]` (2 Anchors) + NMS ទៅជាប្រអប់មុខ
  static List<DetectedFaceBox> decodeScrfdDetections({
    required List<List<double>> scoresPerStride,
    required List<List<double>> bboxesPerStride,
    int inputSize = 640,
    double detScale = 1.0,
    double origW = 640.0,
    double origH = 640.0,
    double scoreThreshold = 0.50,
    double iouThreshold = 0.40,
  }) {
    const List<int> strides = <int>[8, 16, 32];
    const int numAnchors = 2;
    final List<DetectedFaceBox> candidates = <DetectedFaceBox>[];

    for (int sIdx = 0; sIdx < strides.length; sIdx++) {
      final int stride = strides[sIdx];
      final List<double> scores = scoresPerStride[sIdx];
      final List<double> bboxes = bboxesPerStride[sIdx];
      final int gridW = inputSize ~/ stride;
      final int gridH = inputSize ~/ stride;

      int anchorIdx = 0;
      for (int gy = 0; gy < gridH; gy++) {
        final double cy = (gy * stride).toDouble();
        for (int gx = 0; gx < gridW; gx++) {
          final double cx = (gx * stride).toDouble();
          for (int a = 0; a < numAnchors; a++) {
            if (anchorIdx >= scores.length || (anchorIdx * 4 + 3) >= bboxes.length) {
              break;
            }
            final double score = scores[anchorIdx];
            if (score >= scoreThreshold) {
              final int bOff = anchorIdx * 4;
              final double x1 =
                  ((cx - bboxes[bOff] * stride) / detScale).clamp(0.0, origW);
              final double y1 = ((cy - bboxes[bOff + 1] * stride) / detScale)
                  .clamp(0.0, origH);
              final double x2 = ((cx + bboxes[bOff + 2] * stride) / detScale)
                  .clamp(0.0, origW);
              final double y2 = ((cy + bboxes[bOff + 3] * stride) / detScale)
                  .clamp(0.0, origH);
              if ((x2 - x1) >= 12.0 && (y2 - y1) >= 12.0) {
                candidates.add(
                  DetectedFaceBox(
                    x1: x1,
                    y1: y1,
                    x2: x2,
                    y2: y2,
                    score: score,
                  ),
                );
              }
            }
            anchorIdx++;
          }
        }
      }
    }

    candidates.sort(
      (DetectedFaceBox a, DetectedFaceBox b) => b.score.compareTo(a.score),
    );
    final List<DetectedFaceBox> kept = <DetectedFaceBox>[];
    for (final DetectedFaceBox box in candidates) {
      bool suppressed = false;
      for (final DetectedFaceBox prev in kept) {
        if (_iou(box, prev) > iouThreshold) {
          suppressed = true;
          break;
        }
      }
      if (!suppressed) kept.add(box);
    }
    return kept;
  }

  static double _iou(DetectedFaceBox a, DetectedFaceBox b) {
    final double xx1 = math.max(a.x1, b.x1);
    final double yy1 = math.max(a.y1, b.y1);
    final double xx2 = math.min(a.x2, b.x2);
    final double yy2 = math.min(a.y2, b.y2);
    final double inter = math.max(0.0, xx2 - xx1) * math.max(0.0, yy2 - yy1);
    final double union = a.area + b.area - inter;
    return union > 0 ? inter / union : 0.0;
  }

  Float32List _buildGenderInputTensor({
    required Uint8List rgba,
    required int imgW,
    required int imgH,
    required DetectedFaceBox box,
  }) {
    // ត្រូវតាម InsightFace attribute.py៖ crop 1.5x ជុំវិញចំណុចកណ្ដាលមុខ ទំហំ 96×96 RGB [0..255]
    final double cx = (box.x1 + box.x2) * 0.5;
    final double cy = (box.y1 + box.y2) * 0.5;
    final double side = math.max(box.width, box.height) * 1.5;
    final double half = side * 0.5;

    const int plane = _genderInputSize * _genderInputSize;
    final Float32List tensor = Float32List(3 * plane);

    for (int y = 0; y < _genderInputSize; y++) {
      final double sy = (cy - half) + ((y + 0.5) / _genderInputSize) * side;
      final int srcY = sy.round().clamp(0, imgH - 1);
      final int dstRow = y * _genderInputSize;
      final int srcRow = srcY * imgW;
      for (int x = 0; x < _genderInputSize; x++) {
        final double sx = (cx - half) + ((x + 0.5) / _genderInputSize) * side;
        final int srcX = sx.round().clamp(0, imgW - 1);
        final int rgbaIdx = (srcRow + srcX) * 4;
        final int outIdx = dstRow + x;
        // genderage.onnx មាន _minusscalar0 & _mulscalar0 ស្រាប់ -> បញ្ចូល [0..255] RGB
        tensor[outIdx] = rgba[rgbaIdx].toDouble();
        tensor[plane + outIdx] = rgba[rgbaIdx + 1].toDouble();
        tensor[2 * plane + outIdx] = rgba[rgbaIdx + 2].toDouble();
      }
    }
    return tensor;
  }

  Future<({FaceGender gender, double confidence})?> _classifyGender({
    required OrtSession gen,
    required Float32List input,
  }) async {
    OrtValue? inTensor;
    Map<String, OrtValue>? outputs;
    try {
      inTensor = await OrtValue.fromList(
        input,
        const <int>[1, 3, _genderInputSize, _genderInputSize],
      );
      final String inputName = gen.inputNames.first;
      outputs = await gen.run(<String, OrtValue>{inputName: inTensor});
      final List<dynamic> fc1 = await outputs.values.first.asFlattenedList();
      if (fc1.length < 2) return null;
      return decodeGenderLogits(
        (fc1[0] as num).toDouble(),
        (fc1[1] as num).toDouble(),
      );
    } finally {
      await inTensor?.dispose();
      if (outputs != null) {
        for (final OrtValue val in outputs.values) {
          await val.dispose();
        }
      }
    }
  }

  /// បម្លែង Logit របស់ `genderage.onnx` (`fc1[0]` = Female, `fc1[1]` = Male) ទៅជាភេទ និង Confidence
  static ({FaceGender gender, double confidence}) decodeGenderLogits(
    double femaleLogit,
    double maleLogit,
  ) {
    final double maxLogit = math.max(femaleLogit, maleLogit);
    final double expF = math.exp(femaleLogit - maxLogit);
    final double expM = math.exp(maleLogit - maxLogit);
    final double sum = expF + expM;
    final double probF = expF / sum;
    final double probM = expM / sum;
    if (probF >= probM) {
      return (gender: FaceGender.female, confidence: probF);
    }
    return (gender: FaceGender.male, confidence: probM);
  }

  Future<void> release() async {
    await _detSession?.close();
    await _genderSession?.close();
    _detSession = null;
    _genderSession = null;
  }
}
