// Servicio de demostración: responde como el servidor a un identificador
// repetido (ADR-005).

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/ranches/preview_ranch_service.dart';
import 'package:ovimobile/ranches/ranch_service.dart';

import '../support/ranch_fakes.dart';

const _operationId = '3f2b8c1e-4d5a-4b6c-8d7e-9f0a1b2c3d4e';

void main() {
  test('el mismo identificador con el mismo contenido devuelve el mismo '
      'rancho', () async {
    final service = PreviewRanchService(delay: Duration.zero);
    final first = await service.createRanch(
      draftNamed(newRanchName),
      operationId: _operationId,
    );
    final second = await service.createRanch(
      draftNamed(newRanchName),
      operationId: _operationId,
    );
    expect(identical(first, second), isTrue);
  });

  test('el mismo identificador con otro contenido es un conflicto de '
      'idempotencia y no crea nada', () async {
    final service = PreviewRanchService(delay: Duration.zero);
    final first = await service.createRanch(
      draftNamed(newRanchName),
      operationId: _operationId,
    ) as RanchCreated;
    final conflict = await service.createRanch(
      draftNamed('Rancho Ficticio Distinto'),
      operationId: _operationId,
    );
    expect(conflict, isA<RanchCreationConflict>());
    expect(
      (conflict as RanchCreationConflict).message.title,
      describeErrorCode('IDEMPOTENCY_CONFLICT').title,
    );
    // El primer resultado se conserva.
    final again = await service.createRanch(
      draftNamed(newRanchName),
      operationId: _operationId,
    );
    expect(identical(again, first), isTrue);
  });
}
