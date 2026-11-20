import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/device_storage.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;

const _ranch = 'rancho-ficticio-persistencia';
const _device = 'dispositivo-ficticio-persistencia';
const _authorization = 'autorizacion-ficticia-persistencia';
const _draftId = 'borrador-ficticio-persistencia';
const _draftPayload = {'peso_kg': 41};
const _operationPayload = {'peso_kg': 42};
const _keys = FlutterSecureStorage(aOptions: localKeyAndroidOptions);

void _check(bool condition, String code) {
  if (!condition) throw _CheckFailed(code);
}

final class _CheckFailed implements Exception {
  const _CheckFailed(this.code);
  final String code;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kDebugMode ||
      !Platform.isAndroid ||
      !const bool.fromEnvironment('OVI_ANDROID_PERSISTENCE_HARNESS')) {
    return;
  }
  final route = RegExp(
    r'^/persistence/(prepare|verify|cleanup)/([0-9a-f]{32})$',
  ).firstMatch(PlatformDispatcher.instance.defaultRouteName);
  if (route == null) return;
  runApp(const SizedBox.shrink());
  final phase = route.group(1)!;
  final run = route.group(2)!;
  try {
    final harness = await _Harness.create(run);
    final marker = switch (phase) {
      'prepare' => await harness.prepare(),
      'verify' => await harness.verify(),
      _ => await harness.cleanup(),
    };
    debugPrint('OVI_PERSISTENCE $run $marker $pid');
  } on _CheckFailed catch (error) {
    debugPrint('OVI_PERSISTENCE $run FAILED $pid ${error.code}');
  } catch (error) {
    // Platform errors can contain paths, SQL arguments, or key material.
    debugPrint('OVI_PERSISTENCE $run FAILED $pid ${error.runtimeType}');
  }
}

final class _Harness {
  _Harness(this.run, this.control);

  static Future<_Harness> create(String run) async {
    final directory = await const SqlCipherDatabaseOpener().databaseDirectory();
    return _Harness(
      run,
      File(path.join(directory, 'ovi-persistence-$run.json')),
    );
  }

  final String run;
  final File control;
  final LocalStoreFactory factory = deviceLocalStoreFactory();
  String get accountA => 'cuenta-ficticia-persistencia-a-$run';
  String get accountB => 'cuenta-ficticia-persistencia-b-$run';
  File get temporary => File('${control.path}.tmp');

  String _keyEntry(String account) =>
      AccountStorageNames.forAccount(account).keyEntry;

  Future<String> prepare() async {
    _check(!await control.exists() && !await temporary.exists(), 'run-exists');
    for (final account in [accountA, accountB]) {
      _check(
        !await File(await factory.pathFor(account)).exists() &&
            await _keys.read(key: _keyEntry(account)) == null,
        'account-exists',
      );
    }

    final access = _HarnessAccess()..select(accountA, authorized: true);
    final controller = LocalStoreController(
      access: access,
      openStore: factory.open,
    );
    late String operationId;
    try {
      await controller.idle;
      final store = controller.requireStore();
      await store.drafts.save(
        const Draft(
          draftId: _draftId,
          ranchId: _ranch,
          kind: 'WEIGHT_CREATE',
          payload: _draftPayload,
        ),
      );
      final prepared = await store.queue.prepare(
        const OperationCapture(
          ranchId: _ranch,
          deviceId: _device,
          kind: 'WEIGHT_CREATE',
          authorizationRef: _authorization,
          payload: _operationPayload,
        ),
      );
      await store.queue.enqueue(prepared);
      operationId = prepared.operationId;
      access.select(accountA, authorized: false);
      await controller.idle;
      _check(
        store.isClosed && controller.closeFailure == null,
        'prepare-close',
      );
    } finally {
      controller.dispose();
      await controller.idle;
      access.dispose();
    }
    await temporary.writeAsString(
      jsonEncode({
        'run': run,
        'pid': pid,
        'draft': _draftId,
        'operation': operationId,
      }),
      flush: true,
    );
    await temporary.rename(control.path);
    return 'PREPARED';
  }

  Future<void> _rejectOld(Future<Object?> Function() read) async {
    try {
      await read();
    } on LocalAccessDenied {
      return;
    }
    throw const _CheckFailed('stale-reference');
  }

  Future<void> _verifyA(
    LocalStore store,
    String draftId,
    String operationId,
  ) async {
    _check(store.accountId == accountA, 'account-a');
    final draft = await store.drafts.find(_ranch, draftId);
    _check(
      draft?.draftId == draftId && mapEquals(draft?.payload, _draftPayload),
      'draft-recovery',
    );
    final operation = await store.queue.find(_ranch, operationId);
    _check(
      operation?.operationId == operationId &&
          operation?.state == OperationState.onDevice &&
          mapEquals(operation?.payload, _operationPayload),
      'operation-recovery',
    );
    final pending = await store.queue.pending(_ranch);
    _check(
      pending.length == 1 && pending.single.operationId == operationId,
      'pending-identity',
    );
  }

  Future<String> verify() async {
    final checkpoint =
        jsonDecode(await control.readAsString()) as Map<String, dynamic>;
    final previousPid = checkpoint['pid'];
    final draftId = checkpoint['draft'];
    final operationId = checkpoint['operation'];
    _check(
      checkpoint['run'] == run &&
          previousPid is int &&
          previousPid > 0 &&
          previousPid != pid,
      'process-identity',
    );
    if (draftId != _draftId ||
        operationId is! String ||
        !RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(operationId)) {
      throw const _CheckFailed('checkpoint-identifiers');
    }
    _check(
      await File(await factory.pathFor(accountA)).exists() &&
          await _keys.read(key: _keyEntry(accountA)) != null,
      'persisted-file-key',
    );
    final access = _HarnessAccess()..select(accountA, authorized: false);
    final opened = <String>[];
    final controller = LocalStoreController(
      access: access,
      openStore: (account) {
        opened.add(account);
        return factory.open(account);
      },
    );
    try {
      await controller.idle;
      _check(controller.store == null && opened.isEmpty, 'unauthorized-open');
      await _rejectOld(() async => controller.requireStore());

      access.select(accountA, authorized: true);
      await controller.idle;
      final firstA = controller.requireStore();
      await _verifyA(firstA, _draftId, operationId);

      access.select(accountB, authorized: true);
      await controller.idle;
      final storeB = controller.requireStore();
      _check(storeB.accountId == accountB && firstA.isClosed, 'account-switch');
      _check(
        await storeB.drafts.find(_ranch, _draftId) == null &&
            await storeB.queue.find(_ranch, operationId) == null &&
            (await storeB.queue.pending(_ranch)).isEmpty,
        'account-isolation',
      );
      await _rejectOld(() => firstA.queue.find(_ranch, operationId));

      access.select(accountA, authorized: true);
      await controller.idle;
      final secondA = controller.requireStore();
      _check(
        !identical(firstA, secondA) &&
            storeB.isClosed &&
            listEquals(opened, [accountA, accountB, accountA]),
        'reopen-sequence',
      );
      await _verifyA(secondA, _draftId, operationId);
      await _rejectOld(() => firstA.drafts.find(_ranch, _draftId));
      await _rejectOld(() => storeB.queue.find(_ranch, operationId));
      access.select(accountA, authorized: false);
      await controller.idle;
      _check(
        secondA.isClosed && controller.closeFailure == null,
        'verify-close',
      );
    } finally {
      controller.dispose();
      await controller.idle;
      access.dispose();
    }
    return 'VERIFIED';
  }

  Future<String> cleanup() async {
    for (final account in [accountA, accountB]) {
      final database = await factory.pathFor(account);
      await cipher.deleteDatabase(database);
      await _keys.delete(key: _keyEntry(account));
      _check(
        !await File(database).exists() &&
            await _keys.read(key: _keyEntry(account)) == null,
        'cleanup-account',
      );
    }
    for (final file in [control, temporary]) {
      if (await file.exists()) await file.delete();
    }
    return 'CLEANED';
  }
}

final class _HarnessAccess extends ChangeNotifier
    implements LocalStoreAccessSource {
  LocalStoreAccessContext? _context;
  int _generation = 0;

  void select(String account, {required bool authorized}) {
    final generation = ++_generation;
    _context = authorized
        ? (
            identity: (accountId: account, deviceId: _device),
            authorizationId: _authorization,
            permission: (
              ranchId: _ranch,
              section: 'weights',
              capability: OfflineCapability.consult,
            ),
            generation: generation,
            lockGeneration: generation,
          )
        : null;
    notifyListeners();
  }

  @override
  Listenable get localStoreAccessChanges => this;

  @override
  LocalStoreAccessDecision? get localStoreAccess => switch (_context) {
    final context? => (context: context, remaining: const Duration(minutes: 5)),
    null => null,
  };

  @override
  bool allowsStorage(
    LocalStoreAccessContext context,
    OfflinePermission permission,
  ) =>
      _context == context &&
      permission.ranchId == _ranch &&
      permission.section == 'weights';
}
