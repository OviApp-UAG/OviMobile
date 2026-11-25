import 'dart:typed_data';

import 'evidence_models.dart';

/// Platform adapters must bound their reads and manage any private temporary
/// files. This stage does not ship a platform picker or a disk-backed source.
abstract interface class EvidenceSource {
  /// Returns encoded bytes or null if the user cancels.
  Future<Uint8List?> select(EvidenceScope scope);
}
