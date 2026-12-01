import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/evidence/evidence_models.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/operation_queue.dart';

import '../support/storage_fakes.dart';

void main() {
  test(
    'una captura y su foto conservan identidades tras corte y reanudación',
    () async {
      final phone = await FakePhone.create();
      addTearDown(phone.dispose);
      const identity = (accountId: 'autor', deviceId: 'dispositivo-ficticio-1');
      const grant = 'autorizacion-ficticia-1';
      final store = await phone.factory().open(identity.accountId);
      bindDraftAccess(store, 'rancho', queueMaintenance: (_, _, _) => true);
      final oldId = await enqueueTestOperation(
        store.queue,
        fakeOperation(ranchId: 'rancho'),
      );
      await store.queue.recordReceipt(
        'rancho',
        OperationReceipt(
          operationId: oldId,
          status: ReceiptStatus.confirmed,
          receivedAt: DateTime.utc(2026, 11, 18),
          resourceId: 'dato-privado',
        ),
      );
      await store.drafts.save(
        const Draft(
          draftId: 'borrador-privado',
          ranchId: 'rancho',
          kind: 'BIRTH_CREATE',
          payload: {'dato': 'privado'},
        ),
      );
      final photo = CapturePhoto(
        ProcessedEvidenceImage.jpeg(Uint8List.fromList([8, 3, 1])),
      );
      final id = await enqueueTestOperation(
        store.queue,
        OperationCapture(
          ranchId: 'rancho',
          deviceId: identity.deviceId,
          kind: 'BIRTH_CREATE',
          authorizationRef: grant,
          effectiveDate: '2026-11-18',
          payload: const {'dato': 'privado'},
          photos: [photo],
        ),
      );
      await store.close();
      final db = await phone.rawOpen(phone.pathOf(identity.accountId));
      addTearDown(db.close);
      var attempts = 0;
      var capturePosts = 0;
      var reviewed = false;
      http.Response reply(
        Object? data,
        int status, [
        Map<String, Object?>? receipt,
      ]) => http.Response(
        jsonEncode({
          'success': true,
          'data': data,
          'meta': {'request_id': 'r', 'receipt': ?receipt},
        }),
        status,
        headers: {'x-request-id': 'r'},
      );
      Map<String, Object?> ack(String op, String status) => {
        'operation_id': op,
        'status': status,
        'received_at': '2026-11-18T19:00:00Z',
        'restricted_channel': true,
        'purge_local_copy': true,
      };
      final client = ApiClient(
        config: ApiConfig.parse('https://example.test') as ApiConfigured,
        accessTokenProvider: () => 'token-de-ensayo',
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('auth/me/')) {
            return reply({
              'id': identity.accountId,
              'device_id': identity.deviceId,
            }, 200);
          }
          if (req.url.path.endsWith('operations/')) {
            capturePosts++;
            final body = jsonDecode(req.body) as Map;
            expect(body['operation_id'], id);
            expect(body['declared_evidence'], [
              {'file_id': photo.fileId, 'sha256': photo.image.hash},
            ]);
            return reply(null, 202, ack(id, 'UNDER_REVIEW'));
          }
          if (req.url.path.endsWith('/$id/')) {
            return reply(
              null,
              200,
              ack(id, reviewed ? 'CONFIRMED' : 'UNDER_REVIEW'),
            );
          }
          expect(req.url.path, endsWith('/$id/evidence/'));
          expect(
            req.headers['content-type'],
            startsWith('multipart/form-data'),
          );
          final body = latin1.decode(req.bodyBytes);
          expect(body, contains(photo.fileId));
          expect(body, contains(photo.uploadId));
          attempts++;
          if (attempts == 1) throw http.ClientException('Corte simulado');
          return reply(null, 201, ack(photo.uploadId, 'CONFIRMED'));
        }),
      );
      Future<void> deliver() async {
        final opening = await phone.factory().open(identity.accountId);
        try {
          await opening.deliver(client, identity, () => true, (id, ranch) {
            expect(id, grant);
            expect(ranch, 'rancho');
          });
        } finally {
          await opening.close();
        }
      }

      await deliver();
      expect(
        (await db.query('operations')).map((o) => o['payload']),
        everyElement('{}'),
      );
      expect(
        (await db.query(
          'receipts',
          where: 'operation_id = ?',
          whereArgs: [oldId],
        )).single['resource_id'],
        isNull,
      );
      expect(await db.query('drafts'), isEmpty);
      expect(await db.query('visible_operations'), isEmpty);
      expect(
        (await db.query('withdrawn_grants')).single['authorization_ref'],
        grant,
      );
      expect(attempts, 0);
      reviewed = true;
      await deliver();
      expect((await db.query('delivery_photos')).single['bytes'], [8, 3, 1]);
      await deliver();
      final saved = (await db.query('delivery_photos')).single;
      expect(saved['bytes'], isNull);
      expect(saved['receipt_status'], 'CONFIRMED');
      expect(capturePosts, 1);
      expect(attempts, 2);
    },
  );
}
