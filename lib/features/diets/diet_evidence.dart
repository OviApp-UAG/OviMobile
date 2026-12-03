import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/operation_id.dart';
import '../evidence/evidence_source.dart';

class DietEvidenceSourceScope extends InheritedWidget {
  const DietEvidenceSourceScope({
    super.key,
    required this.source,
    required super.child,
  });

  final EvidenceSource? source;

  static EvidenceSource? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<DietEvidenceSourceScope>()
      ?.source;

  @override
  bool updateShouldNotify(DietEvidenceSourceScope oldWidget) =>
      source != oldWidget.source;
}

enum DietReviewPurpose {
  profile('NUTRITION_PROFILE_REVIEW'),
  formula('NUTRITION_FORMULA_REVIEW');

  const DietReviewPurpose(this.apiCode);
  final String apiCode;
}

typedef DietReviewDocument = ({
  String resourceId,
  DietReviewPurpose purpose,
  String accountId,
  String ranchId,
});

final class DietReviewPdf {
  DietReviewPdf._(this.bytes)
    : fileId = newOperationId(),
      operationId = newOperationId(),
      sha256Hash = sha256.convert(bytes).toString();

  static const maxBytes = 10000000;
  static const _signature = [0x25, 0x50, 0x44, 0x46, 0x2d];

  static DietReviewPdf? tryRead(Uint8List bytes) {
    if (bytes.length < _signature.length || bytes.length > maxBytes) {
      return null;
    }
    for (final (index, byte) in _signature.indexed) {
      if (bytes[index] != byte) return null;
    }
    return DietReviewPdf._(Uint8List.fromList(bytes).asUnmodifiableView());
  }

  final Uint8List bytes;
  final String fileId;
  final String operationId;
  final String sha256Hash;
}

abstract interface class DietReviewEvidenceService {
  Future<bool> uploadReviewPdf(
    DietReviewDocument document,
    DietReviewPdf pdf, {
    required bool Function() canSend,
  });
}
