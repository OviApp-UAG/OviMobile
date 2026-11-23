import 'dart:typed_data';

import 'package:crypto/crypto.dart';

typedef EvidenceScope = ({String accountId, String ranchId, String resourceId});

enum LocalEvidenceStage { empty, selecting, processing, ready, failed }

/// Server file states from ADR-006. Local previews do not set these states.
enum ServerEvidenceStatus {
  uploading('UPLOADING'),
  available('AVAILABLE'),
  rejected('REJECTED');

  const ServerEvidenceStatus(this.code);

  final String code;
}

/// Server state is independent of the local image and the owning record.
/// EVIDENCE_PENDING belongs to the record or operation, never to a file.
final class ServerEvidenceFile {
  const ServerEvidenceFile({required this.fileId, required this.status});

  final String fileId;
  final ServerEvidenceStatus status;
}

/// A local selection has its own identity. A future upload may bind a stable
/// server file ID; selecting or processing an image does not confirm receipt.
final class LocalEvidenceIdentity {
  const LocalEvidenceIdentity({
    required this.scope,
    required this.selectionId,
    this.fileId,
  });

  final EvidenceScope scope;
  final int selectionId;
  final String? fileId;
}

const maxProcessedEvidenceBytes = 5000000;

enum EvidenceProblem implements Exception {
  unsupportedFormat,
  damaged,
  sourceTooLarge,
  dimensionsTooLarge,
  animated,
  outputTooLarge,
  processing,
  selection,
}

void checkProcessedEvidenceSize(int length) {
  if (length <= 0) throw EvidenceProblem.processing;
  if (length > maxProcessedEvidenceBytes) throw EvidenceProblem.outputTooLarge;
}

enum EvidenceImageFormat {
  png('PNG', 'image/png'),
  jpeg('JPEG', 'image/jpeg');

  const EvidenceImageFormat(this.label, this.contentType);
  final String label;
  final String contentType;
}

/// Immutable snapshot of the exact processed bytes, kept only in memory.
final class ProcessedEvidenceImage {
  factory ProcessedEvidenceImage.png(Uint8List bytes) =>
      ProcessedEvidenceImage._validated(bytes, EvidenceImageFormat.png);

  factory ProcessedEvidenceImage.jpeg(Uint8List bytes) =>
      ProcessedEvidenceImage._validated(bytes, EvidenceImageFormat.jpeg);

  factory ProcessedEvidenceImage._validated(
    Uint8List bytes,
    EvidenceImageFormat format,
  ) {
    checkProcessedEvidenceSize(bytes.lengthInBytes);
    return ProcessedEvidenceImage._(
      Uint8List.fromList(bytes).asUnmodifiableView(),
      format,
    );
  }

  ProcessedEvidenceImage._(this.bytes, this.format)
    : hash = sha256.convert(bytes).toString();

  final Uint8List bytes;
  final String hash;
  final EvidenceImageFormat format;
  String get contentType => format.contentType;
}
