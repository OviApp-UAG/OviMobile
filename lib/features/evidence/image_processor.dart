import 'dart:typed_data';
import 'dart:ui' as ui;

import 'evidence_models.dart';

abstract interface class EvidenceImageProcessor {
  Future<ProcessedEvidenceImage> process(Uint8List source);
}

/// Uses the Flutter engine to decode a single still image and encode its
/// oriented pixels as a new PNG. The source metadata is not copied.
final class FlutterEvidenceImageProcessor implements EvidenceImageProcessor {
  const FlutterEvidenceImageProcessor();

  // Local resource limits, independent of the 5 MB upload contract.
  static const maxInputBytes = 25000000;
  static const maxSide = 8192;
  static const maxPixels = 16000000;

  @override
  Future<ProcessedEvidenceImage> process(Uint8List source) async {
    if (source.lengthInBytes > maxInputBytes) {
      throw EvidenceProblem.sourceTooLarge;
    }
    _checkContainer(source);

    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? decoded;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(source);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width <= 0 ||
          descriptor.height <= 0 ||
          descriptor.width > maxSide ||
          descriptor.height > maxSide ||
          descriptor.width * descriptor.height > maxPixels) {
        throw EvidenceProblem.dimensionsTooLarge;
      }
      codec = await descriptor.instantiateCodec();
      if (codec.frameCount != 1) throw EvidenceProblem.animated;
      decoded = (await codec.getNextFrame()).image;
    } on EvidenceProblem {
      rethrow;
    } catch (_) {
      throw EvidenceProblem.damaged;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }

    try {
      final png = await decoded.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw EvidenceProblem.processing;
      return ProcessedEvidenceImage.png(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      );
    } on EvidenceProblem {
      rethrow;
    } catch (_) {
      throw EvidenceProblem.processing;
    } finally {
      decoded.dispose();
    }
  }

  static void _checkContainer(Uint8List bytes) {
    bool matches(int offset, List<int> expected) =>
        offset >= 0 &&
        offset + expected.length <= bytes.length &&
        expected.indexed.every((entry) => bytes[offset + entry.$1] == entry.$2);

    if (matches(0, const [0xff, 0xd8, 0xff])) {
      if (!matches(bytes.length - 2, const [0xff, 0xd9])) {
        throw EvidenceProblem.damaged;
      }
    } else if (matches(0, const [137, 80, 78, 71, 13, 10, 26, 10])) {
      // Require the complete terminal IEND chunk, including its CRC.
      if (!matches(bytes.length - 12, const [
        0,
        0,
        0,
        0,
        73,
        69,
        78,
        68,
        174,
        66,
        96,
        130,
      ])) {
        throw EvidenceProblem.damaged;
      }
    } else if (matches(0, 'RIFF'.codeUnits) && matches(8, 'WEBP'.codeUnits)) {
      if (bytes.length < 20 ||
          ByteData.sublistView(bytes).getUint32(4, Endian.little) + 8 !=
              bytes.length) {
        throw EvidenceProblem.damaged;
      }
    } else {
      throw EvidenceProblem.unsupportedFormat;
    }
  }
}
