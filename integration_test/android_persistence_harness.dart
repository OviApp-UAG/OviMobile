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
const _kind = 'WEIGHT_CREATE';
const _device = 'dispositivo-ficticio-persistencia';
const _authorization = 'autorizacion-ficticia-persistencia';
const _draftId = 'borrador-ficticio-persistencia';
const _draftPayload = {'peso_kg': 41};
const _capture = OperationCapture(
  ranchId: _ranch,
  deviceId: _device,
  kind: _kind,
  authorizationRef: _authorization,
  payload: _draftPayload,
);
final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);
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
    final evidence = switch (marker) {
      'PREPARED' => ' INTENT_ONLY',
      'VERIFIED' =>
        ' INTENT_SQLITE SINGLE_OPERATION REPLAY_STABLE CONFLICT SCOPE_ISOLATED',
      _ => '',
    };
    debugPrint('OVI_PERSISTENCE $run $marker $pid$evidence');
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
    late String intentId;
    try {
      await controller.idle;
      final store = controller.requireStore();
      await store.drafts.save(
        const Draft(
          draftId: _draftId,
          ranchId: _ranch,
          kind: _kind,
          payload: _draftPayload,
        ),
      );
      intentId = await store.queue.registerIntent(
        _ranch,
        _kind,
        draftId: _draftId,
      );
      final operationId = await store.queue.promoteIntent(intentId, _capture);
      _check(
        intentId != operationId &&
            _uuid.hasMatch(operationId) &&
            (await store.queue.findIntent(
                  _ranch,
                  _kind,
                  intentId,
                ))?.operationId ==
                operationId,
        'prepare-promotion',
      );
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
      jsonEncode({'run': run, 'pid': pid, 'intent': intentId}),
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

  Future<void> _verifyA(LocalStore store, String operationId) async {
    _check(store.accountId == accountA, 'account-a');
    final draft = await store.drafts.find(_ranch, _draftId);
    _check(
      draft?.draftId == _draftId && mapEquals(draft?.payload, _draftPayload),
      'draft-recovery',
    );
    final operation = await store.queue.find(_ranch, operationId);
    _check(
      operation?.operationId == operationId &&
          operation?.state == OperationState.onDevice &&
          mapEquals(operation?.payload, _draftPayload),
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
    final intentId = checkpoint['intent'];
    _check(
      checkpoint['run'] == run &&
          previousPid is int &&
          previousPid > 0 &&
          previousPid != pid,
      'process-identity',
    );
    if (checkpoint.length != 3 ||
        intentId is! String ||
        !_uuid.hasMatch(intentId)) {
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
      final intent = await firstA.queue.findIntent(_ranch, _kind, intentId);
      final operationId = intent?.operationId;
      if (intent?.id != intentId ||
          operationId == null ||
          operationId == intentId ||
          !_uuid.hasMatch(operationId)) {
        throw const _CheckFailed('intent-recovery');
      }
      await _verifyA(firstA, operationId);
      _check(
        await firstA.queue.promoteIntent(intentId, _capture) == operationId,
        'replay-identity',
      );
      try {
        await firstA.queue.promoteIntent(
          intentId,
          const OperationCapture(
            ranchId: _ranch,
            deviceId: _device,
            kind: _kind,
            authorizationRef: _authorization,
            payload: {'peso_kg': 42},
          ),
        );
        throw const _CheckFailed('missing-capture-conflict');
      } on CaptureIntentConflict {
        await _verifyA(firstA, operationId);
      }

      access.select(accountB, authorized: true);
      await controller.idle;
      final storeB = controller.requireStore();
      _check(storeB.accountId == accountB && firstA.isClosed, 'account-switch');
      _check(
        await storeB.drafts.find(_ranch, _draftId) == null &&
            await storeB.queue.findIntent(_ranch, _kind, intentId) == null &&
            await storeB.queue.find(_ranch, operationId) == null &&
            (await storeB.queue.pending(_ranch)).isEmpty,
        'account-isolation',
      );
      await _rejectOld(() => firstA.queue.findIntent(_ranch, _kind, intentId));

      for (final (device, ranch, section, kind) in [
        ('dispositivo-ficticio-ajeno', _ranch, 'weights', _kind),
        (_device, 'rancho-ficticio-ajeno', 'weights', _kind),
        (_device, _ranch, 'reproduction', 'BIRTH_CREATE'),
      ]) {
        access.select(
          accountA,
          authorized: true,
          device: device,
          ranch: ranch,
          section: section,
        );
        await controller.idle;
        final restricted = controller.requireStore();
        _check(
          restricted.accountId == accountA &&
              await restricted.queue.findIntent(ranch, kind, intentId) == null,
          'intent-scope-isolation',
        );
      }

      access.select(accountA, authorized: true);
      await controller.idle;
      final secondA = controller.requireStore();
      _check(
        !identical(firstA, secondA) &&
            storeB.isClosed &&
            listEquals(opened, [
              accountA,
              accountB,
              accountA,
              accountA,
              accountA,
              accountA,
            ]),
        'reopen-sequence',
      );
      _check(
        (await secondA.queue.findIntent(
              _ranch,
              _kind,
              intentId,
            ))?.operationId ==
            operationId,
        'intent-reopen',
      );
      await _verifyA(secondA, operationId);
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

  void select(
    String account, {
    required bool authorized,
    String device = _device,
    String ranch = _ranch,
    String section = 'weights',
  }) {
    final generation = ++_generation;
    _context = authorized
        ? (
            identity: (accountId: account, deviceId: device),
            authorizationId: _authorization,
            permission: (
              ranchId: ranch,
              section: section,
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
      permission.ranchId == context.permission.ranchId &&
      permission.section == context.permission.section;
}
