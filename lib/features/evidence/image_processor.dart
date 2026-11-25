import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

import 'evidence_models.dart';

abstract interface class EvidenceImageProcessor {
  Future<ProcessedEvidenceImage> process(Uint8List source);
}

/// The Flutter engine decodes one still image and applies its orientation.
/// Every output is encoded from the resulting pixels without source metadata.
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
      final png = await _pngWithinLimit(decoded);
      if (png != null) return ProcessedEvidenceImage.png(png);

      final pixels = await decoded.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (pixels == null) throw EvidenceProblem.processing;
      final encoded = await compute(_encodeCompact, (
        rgba: pixels.buffer.asUint8List(
          pixels.offsetInBytes,
          pixels.lengthInBytes,
        ),
        width: decoded.width,
        height: decoded.height,
      ));
      return switch (encoded) {
        (EvidenceImageFormat.jpeg, final bytes) => ProcessedEvidenceImage.jpeg(
          bytes,
        ),
        (EvidenceImageFormat.png, final bytes) => ProcessedEvidenceImage.png(
          bytes,
        ),
        null => throw EvidenceProblem.outputTooLarge,
      };
    } on EvidenceProblem {
      rethrow;
    } catch (_) {
      throw EvidenceProblem.processing;
    } finally {
      decoded.dispose();
    }
  }

  static Future<Uint8List?> _pngWithinLimit(ui.Image image) async {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw EvidenceProblem.processing;
    return png.lengthInBytes <= maxProcessedEvidenceBytes
        ? png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes)
        : null;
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

typedef _PixelFrame = ({Uint8List rgba, int width, int height});
typedef _EncodedImage = (EvidenceImageFormat, Uint8List);

/// At most two JPEG qualities and one 20% size reduction. Keep chroma detail
/// and transparency, and leave smaller images at their original dimensions.
_EncodedImage? _encodeCompact(_PixelFrame frame) {
  final pixels = img.Image.fromBytes(
    width: frame.width,
    height: frame.height,
    bytes: frame.rgba.buffer,
    bytesOffset: frame.rgba.offsetInBytes,
    order: img.ChannelOrder.rgba,
  );
  var opaque = true;
  for (var index = 3; index < frame.rgba.length; index += 4) {
    if (frame.rgba[index] != 255) {
      opaque = false;
      break;
    }
  }
  if (opaque) {
    for (final quality in [90, 82]) {
      final jpeg = img.encodeJpg(pixels, quality: quality);
      if (jpeg.length <= maxProcessedEvidenceBytes) {
        return (EvidenceImageFormat.jpeg, jpeg);
      }
    }
  }

  // This is a technical floor for automatic reduction, not a general
  // dimension minimum for accepting the user's original image.
  if (math.min(frame.width, frame.height) < 960) return null;
  final reduced = img.copyResize(
    pixels,
    width: (frame.width * 0.8).round(),
    height: (frame.height * 0.8).round(),
    interpolation: img.Interpolation.average,
  );
  final format = opaque ? EvidenceImageFormat.jpeg : EvidenceImageFormat.png;
  final bytes = opaque
      ? img.encodeJpg(reduced, quality: 82)
      : img.encodePng(reduced);
  return bytes.length <= maxProcessedEvidenceBytes ? (format, bytes) : null;
}
