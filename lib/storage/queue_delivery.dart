import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqflite_sqlcipher/sqlite_api.dart';

import '../api/api_client.dart';
import '../api/api_result.dart';
import '../session/session_protection_ports.dart';
import 'storage_clock.dart';

/// Internal transport over one account's SQLCipher connection. No payload is
/// returned to presentation, including when the original ranch access ended.
Future<void> deliverQueue(
  Database db,
  ApiClient api,
  OfflineIdentity identity,
  bool Function() isCurrent,
  void Function(String, String) onWithdrawn,
) async {
  final pinned = await api.forDelivery(isCurrent);
  if (pinned == null) return;
  final me = await pinned.get('auth/me/');
  if (me is! ApiSuccess ||
      me.data is! Map ||
      (me.data as Map)['id'] != identity.accountId ||
      (me.data as Map)['device_id'] != identity.deviceId ||
      !isCurrent()) {
    return;
  }

  final candidates = await db.rawQuery(
    '''
SELECT o.operation_id FROM operations o
WHERE device_id = ? AND authorization_ref IS NOT NULL AND (
  state IN ('ON_DEVICE','SENDING','UNDER_REVIEW','EVIDENCE_PENDING') OR
  (state = 'CONFIRMED' AND EXISTS (
    SELECT 1 FROM delivery_photos p WHERE p.operation_id = o.operation_id AND p.bytes IS NOT NULL)))
ORDER BY created_at, rowid''',
    [identity.deviceId],
  );
  for (final row in candidates) {
    if (!isCurrent()) return;
    final id = row['operation_id']! as String;
    final capture = await db.transaction((txn) async {
      final rows = await txn.query(
        'operations',
        where: 'operation_id = ? AND device_id = ?',
        whereArgs: [id, identity.deviceId],
      );
      if (rows.isEmpty) return null;
      final item = rows.single;
      if (item['state'] == 'ON_DEVICE') {
        await txn.update(
          'operations',
          {'state': 'SENDING'},
          where: 'operation_id = ?',
          whereArgs: [id],
        );
      }
      return item;
    });
    if (capture == null || !isCurrent()) continue;
    final photos = await db.query(
      'delivery_photos',
      columns: ['file_id', 'upload_id', 'sha256'],
      where: 'operation_id = ?',
      whereArgs: [id],
      orderBy: 'rowid',
    );
    ApiResult? result;
    if (capture['state'] != 'ON_DEVICE') {
      result = await pinned.get('sync/operations/$id/');
    }
    if (!isCurrent()) return;
    if (result == null ||
        (result is ApiNormalizedError &&
            result.statusCode == 404 &&
            capture['state'] == 'SENDING')) {
      result = await pinned.post(
        'sync/operations/',
        body: {
          'operation_id': id,
          'device_id': identity.deviceId,
          'ranch_id': capture['ranch_id'],
          'authorization_id': capture['authorization_ref'],
          'kind': capture['kind'],
          'resource_id': capture['resource_id'],
          'base_version': capture['base_version'],
          'fecha_efectiva': capture['effective_date'],
          'capture_context': jsonDecode(
            capture['capture_context'] as String? ?? '{}',
          ),
          'payload': jsonDecode(capture['payload']! as String),
          if (capture['supersedes_operation_id'] != null)
            'supersedes_operation_id': capture['supersedes_operation_id'],
          if (photos.isNotEmpty)
            'declared_evidence': [
              for (final photo in photos)
                {'file_id': photo['file_id'], 'sha256': photo['sha256']},
            ],
        },
      );
    }
    if (!isCurrent()) return;
    if (result is ApiTransportError) return;
    final receipt = result.receipt;
    if (receipt is! ApiReceipt || receipt.operationId != id) continue;
    final grant = capture['authorization_ref']! as String;
    final restricted = receipt.purgeLocalCopy;
    if (restricted) onWithdrawn(grant, capture['ranch_id']! as String);
    if (!await _storeReceipt(db, capture, receipt)) continue;
    if (!isCurrent()) return;
    if (receipt.status != ApiReceiptStatus.confirmed &&
        receipt.status != ApiReceiptStatus.evidencePending) {
      continue;
    }
    if (!restricted && receipt.resourceId == null) continue;
    for (final photo in photos) {
      if (!isCurrent()) return;
      final fileId = photo['file_id']! as String;
      final bytesRow = await db.query(
        'delivery_photos',
        columns: ['bytes'],
        where: 'operation_id = ? AND file_id = ? AND receipt_status IS NULL',
        whereArgs: [id, fileId],
      );
      if (bytesRow.isEmpty) continue;
      final bytes = bytesRow.single['bytes'] as Uint8List?;
      if (bytes == null ||
          sha256.convert(bytes).toString() != photo['sha256']) {
        continue;
      }
      final uploadId = photo['upload_id']! as String;
      final uploaded = await pinned.uploadPhoto(
        restricted ? 'sync/operations/$id/evidence/' : 'files/',
        fields: {
          'file_id': fileId,
          'operation_id': uploadId,
          if (!restricted) ...{
            'resource_id': receipt.resourceId!,
            'purpose': capture['kind'] == 'BIRTH_CREATE' ? 'BIRTH' : 'PURCHASE',
            'sha256': photo['sha256']! as String,
          },
        },
        bytes: bytes,
      );
      if (!isCurrent() || uploaded is ApiTransportError) return;
      final ack = uploaded.receipt;
      if (ack is! ApiReceipt ||
          ack.operationId != uploadId ||
          ack.status != ApiReceiptStatus.confirmed &&
              ack.status != ApiReceiptStatus.rejected ||
          restricted && !ack.purgeLocalCopy ||
          !restricted && ack.resourceId != fileId) {
        continue;
      }
      await db.update(
        'delivery_photos',
        {
          if (ack.status == ApiReceiptStatus.confirmed || ack.purgeLocalCopy)
            'bytes': null,
          'receipt_status': ack.status.code,
          'received_at': formatInstant(ack.receivedAt),
        },
        where: 'operation_id = ? AND upload_id = ? AND receipt_status IS NULL',
        whereArgs: [id, uploadId],
      );
    }
  }
}

Future<bool> _storeReceipt(
  Database db,
  Map<String, Object?> capture,
  ApiReceipt receipt,
) => db.transaction((txn) async {
  final id = receipt.operationId;
  final ranch = capture['ranch_id'];
  final now = formatInstant(DateTime.now().toUtc());
  final live = await txn.query(
    'operations',
    columns: ['state'],
    where: 'operation_id = ? AND device_id = ?',
    whereArgs: [id, capture['device_id']],
  );
  if (live.isEmpty) return false;
  final previous = await txn.query(
    'delivery_metadata',
    where: 'operation_id = ?',
    whereArgs: [id],
  );
  final alreadyRestricted =
      previous.isNotEmpty && previous.single['restricted'] == 1;
  if (alreadyRestricted && !receipt.purgeLocalCopy) return false;
  if (!receipt.purgeLocalCopy) {
    final withdrawn = await txn.query(
      'withdrawn_grants',
      columns: ['authorization_ref'],
      where: "device_id = ? AND authorization_ref = ? AND ranch_id = ?",
      whereArgs: [capture['device_id'], capture['authorization_ref'], ranch],
      limit: 1,
    );
    if (withdrawn.isNotEmpty) return false;
  }
  final state = live.single['state'];
  if (state == 'CONFIRMED' && receipt.status != ApiReceiptStatus.confirmed ||
      (state == 'REJECTED' || state == 'CONFLICT') &&
          receipt.status.code != state) {
    return false;
  }
  await txn.update(
    'operations',
    {
      'state': receipt.status.code,
      'updated_at': now,
      if (receipt.purgeLocalCopy) ...{
        'payload': '{}',
        'capture_context': null,
        'resource_id': null,
        'base_version': null,
        'effective_date': null,
        'supersedes_operation_id': null,
      },
    },
    where: 'operation_id = ?',
    whereArgs: [id],
  );
  await txn.insert('receipts', {
    'operation_id': id,
    'ranch_id': ranch,
    'status': receipt.status.code,
    'received_at': formatInstant(receipt.receivedAt),
    'stored_at': now,
    'resource_id': receipt.resourceId,
    'resource_version': receipt.resourceVersion,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
  await txn.insert('delivery_metadata', {
    'operation_id': id,
    'restricted': receipt.purgeLocalCopy ? 1 : 0,
    'client_refs': jsonEncode(receipt.clientRefs),
  }, conflictAlgorithm: ConflictAlgorithm.replace);
  if (!receipt.purgeLocalCopy) return true;
  await txn.insert('withdrawn_grants', {
    'authorization_ref': capture['authorization_ref'],
    'device_id': capture['device_id'],
    'ranch_id': ranch,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  // Other completed units from the same withdrawal already have their own
  // durable acknowledgements. Keep identifiers needed for pending photo uploads.
  const acknowledged = '''
SELECT o.operation_id FROM operations o JOIN receipts r
  ON r.operation_id = o.operation_id AND r.ranch_id = o.ranch_id
WHERE o.authorization_ref = ? AND o.device_id = ? AND o.ranch_id = ?
  AND (o.operation_id = ? OR (r.status = o.state AND o.state IN ('CONFIRMED','REJECTED','CONFLICT')))''';
  final scope = [capture['authorization_ref'], capture['device_id'], ranch, id];
  await txn.update(
    'operations',
    {
      'payload': '{}',
      'capture_context': null,
      'resource_id': null,
      'base_version': null,
      'effective_date': null,
      'supersedes_operation_id': null,
    },
    where: 'operation_id IN ($acknowledged)',
    whereArgs: scope,
  );
  await txn.update(
    'receipts',
    {
      'resource_id': null,
      'resource_version': null,
      'error_code': null,
      'error_message': null,
    },
    where: 'operation_id IN ($acknowledged)',
    whereArgs: scope,
  );
  await txn.rawInsert(
    'INSERT OR REPLACE INTO delivery_metadata(operation_id,restricted,client_refs) '
    "SELECT operation_id, 1, '{}' FROM ($acknowledged)",
    scope,
  );
  await txn.delete(
    'drafts',
    where:
        'ranch_id = ? AND (draft_id IN (SELECT draft_id FROM capture_intents '
        'WHERE operation_id IN ($acknowledged)) OR (draft_id IN (SELECT draft_id FROM draft_grants '
        'WHERE authorization_ref = ? AND device_id = ?) AND NOT EXISTS (SELECT 1 FROM capture_intents i '
        "WHERE i.draft_id = drafts.draft_id AND i.state = 'PROMOTED')))",
    whereArgs: [
      ranch,
      ...scope,
      capture['authorization_ref'],
      capture['device_id'],
    ],
  );
  await txn.delete(
    'download_packages',
    where:
        'ranch_id = ? AND NOT EXISTS (SELECT 1 FROM visible_downloads v '
        'WHERE v.download_id = download_packages.download_id)',
    whereArgs: [ranch],
  );
  return true;
});
