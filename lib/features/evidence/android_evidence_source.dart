import 'dart:io';

import 'package:flutter/services.dart';

import '../../session/session_controller.dart';
import 'evidence_models.dart';
import 'evidence_source.dart';
import 'image_processor.dart';

/// Opens the system document picker with a temporary, read-only URI grant.
final class AndroidEvidenceSource implements EvidenceSource {
  const AndroidEvidenceSource({required this.session, this.pdf = false});

  static const _channel = MethodChannel('com.oviapp.ovimobile/evidence');

  static bool get isAvailable => Platform.isAndroid;

  final SessionController session;
  final bool pdf;

  @override
  Future<Uint8List?> select(EvidenceScope scope) async {
    final initial = session.state;
    if (initial is! ActiveSession ||
        initial.account.id != scope.accountId ||
        initial.activeRanch?.id != scope.ranchId) {
      return null;
    }

    try {
      final bytes = await _channel.invokeMethod<Uint8List>(
        pdf ? 'pickPdf' : 'pickImage',
      );
      if (!identical(initial, session.state)) return null;
      if (bytes != null &&
          bytes.lengthInBytes >
              (pdf ? 10000000 : FlutterEvidenceImageProcessor.maxInputBytes)) {
        throw EvidenceProblem.sourceTooLarge;
      }
      return bytes;
    } on PlatformException catch (error) {
      if (!identical(initial, session.state)) return null;
      throw switch (error.code) {
        'TOO_LARGE' => EvidenceProblem.sourceTooLarge,
        'UNREADABLE' => EvidenceProblem.damaged,
        _ => EvidenceProblem.selection,
      };
    } on MissingPluginException {
      throw EvidenceProblem.selection;
    }
  }
}
