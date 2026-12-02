/// Escrituras en línea de nutrición sin resultado conocido (MOB-033), por
/// cuenta y rancho.
///
/// Validar un perfil o una fórmula, pedir una evaluación y asignar una dieta
/// son acciones en línea con `operation_id` (DOC-002 §1.6.8; las reglas 4.1
/// dejan la validación profesional y la publicación en línea). Ninguna entra
/// en la cola offline: «Acciones en línea no son tipos offline aceptables
/// solo porque tengan `operation_id`».
///
/// Reglas de ADR-005 que se cumplen aquí:
/// - La intención (identificador y contenido) se guarda en el teléfono antes
///   de enviarla; si no se puede guardar, no se envía.
/// - Un reintento reutiliza el mismo identificador y el mismo contenido.
/// - Una escritura en duda nunca se reenvía sin consultar antes su acuse:
///   con acuse se aplica su estado; solo con 404 se reenvía la misma
///   operación; si la consulta falla, la escritura se conserva.
/// - Solo se ve y se reintenta con la misma cuenta y el mismo rancho activo.
///
/// Vive fuera del `MaterialApp` (todo cambio de sesión reinicia el
/// navegador, MOB-006) y guarda en el almacén seguro solo lo necesario para
/// repetir el envío; nunca tokens.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../api/api_result.dart';
import '../../api/operation_id.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import '../../storage/pending_intent_store.dart';
import 'diet_service.dart';

/// Tipo de escritura.
enum DietWriteKind {
  evaluation('EVALUATION'),
  profileValidation('PROFILE_VALIDATION'),
  formulaValidation('FORMULA_VALIDATION'),
  assignment('ASSIGNMENT');

  const DietWriteKind(this.code);
  final String code;

  static DietWriteKind? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Dónde está la escritura conservada.
enum DietWriteState {
  /// En camino; si la aplicación termina así, al volver queda en duda.
  sending('SENDING'),

  /// No se sabe si el servidor la aplicó.
  inDoubt('IN_DOUBT'),

  /// El servidor dijo que no la procesó (401/429) y nunca estuvo en duda.
  notProcessed('NOT_PROCESSED');

  const DietWriteState(this.code);
  final String code;

  static DietWriteState? fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }
}

/// Una escritura conservada: identificador, contenido congelado y estado.
@immutable
final class DietWrite {
  const DietWrite({
    required this.operationId,
    required this.kind,
    required this.accountId,
    required this.ranchId,
    required this.target,
    required this.label,
    required this.path,
    required this.body,
    required this.firstSentAt,
    required this.state,
    this.everInDoubt = false,
    this.lastMessage,
    this.supportReference,
  });

  final String operationId;
  final DietWriteKind kind;
  final String accountId;
  final String ranchId;

  /// Qué toca (perfil, fórmula o animal): una sola escritura conservada por
  /// destino, para no mandar dos decisiones sobre lo mismo.
  final String target;

  /// Descripción para la persona, sin identificadores técnicos.
  final String label;
  final String path;

  /// Contenido exacto enviado, con `operation_id`.
  final Map<String, Object?> body;
  final DateTime firstSentAt;
  final DietWriteState state;

  /// Alguna vez quedó sin resultado conocido: desde entonces un 4xx habla
  /// del reenvío, no del primer envío.
  final bool everInDoubt;
  final UserMessage? lastMessage;
  final String? supportReference;

  DietWrite copyWith({
    DietWriteState? state,
    bool? everInDoubt,
    UserMessage? lastMessage,
    String? supportReference,
  }) => DietWrite(
    operationId: operationId,
    kind: kind,
    accountId: accountId,
    ranchId: ranchId,
    target: target,
    label: label,
    path: path,
    body: body,
    firstSentAt: firstSentAt,
    state: state ?? this.state,
    everInDoubt: everInDoubt ?? this.everInDoubt,
    lastMessage: lastMessage ?? this.lastMessage,
    supportReference: supportReference ?? this.supportReference,
  );

  Map<String, Object?> toJson() => {
    'operation_id': operationId,
    'kind': kind.code,
    'account_id': accountId,
    'ranch_id': ranchId,
    'target': target,
    'label': label,
    'path': path,
    'body': body,
    'first_sent_at': firstSentAt.toUtc().toIso8601String(),
    'state': state.code,
    'ever_in_doubt': everInDoubt,
    if (lastMessage != null)
      'message': {'title': lastMessage!.title, 'action': lastMessage!.action},
    'support_reference': ?supportReference,
  };

  static DietWrite? fromJson(Object? raw, {required String accountId}) {
    if (raw is! Map<String, Object?>) return null;
    final kind = DietWriteKind.fromCode(raw['kind']);
    final state = DietWriteState.fromCode(raw['state']);
    final body = raw['body'];
    final sentAt = raw['first_sent_at'] is String
        ? DateTime.tryParse(raw['first_sent_at']! as String)
        : null;
    final fields = [
      raw['operation_id'],
      raw['ranch_id'],
      raw['target'],
      raw['label'],
      raw['path'],
    ];
    if (kind == null ||
        state == null ||
        body is! Map<String, Object?> ||
        sentAt == null ||
        raw['account_id'] != accountId ||
        fields.any((value) => value is! String || value.isEmpty) ||
        body['operation_id'] != raw['operation_id']) {
      return null;
    }
    final message = raw['message'];
    final everInDoubt = raw['ever_in_doubt'] == true;
    return DietWrite(
      operationId: raw['operation_id']! as String,
      kind: kind,
      accountId: accountId,
      ranchId: raw['ranch_id']! as String,
      target: raw['target']! as String,
      label: raw['label']! as String,
      path: raw['path']! as String,
      body: Map.unmodifiable(body),
      firstSentAt: sentAt,
      // Si la aplicación terminó durante el envío, no se sabe qué pasó.
      state: state == DietWriteState.sending ? DietWriteState.inDoubt : state,
      everInDoubt: everInDoubt || state == DietWriteState.sending,
      lastMessage:
          message is Map<String, Object?> &&
              message['title'] is String &&
              message['action'] is String
          ? UserMessage(
              title: message['title']! as String,
              action: message['action']! as String,
            )
          : null,
      supportReference: raw['support_reference'] is String
          ? raw['support_reference']! as String
          : null,
    );
  }
}

/// Resultado de enviar o reintentar una escritura.
sealed class DietWriteOutcome {
  const DietWriteOutcome(this.write);
  final DietWrite write;
}

/// Aplicada. [data] es la respuesta del envío, o `null` si se supo por el
/// acuse (que solo da identidad y versión del recurso).
final class DietWriteApplied extends DietWriteOutcome {
  const DietWriteApplied(super.write, {this.data, this.receipt});
  final Object? data;
  final ApiReceipt? receipt;
}

/// Recibida para revisión; todavía no aplicada.
final class DietWriteUnderReview extends DietWriteOutcome {
  const DietWriteUnderReview(super.write);
}

/// No se aplicó por una regla conocida o un conflicto.
final class DietWriteRefused extends DietWriteOutcome {
  const DietWriteRefused(
    super.write, {
    required this.message,
    this.details = const [],
    this.serverMessage,
    this.supportReference,
  });
  final UserMessage message;
  final List<ApiErrorDetail> details;
  final String? serverMessage;
  final String? supportReference;
}

/// Sigue conservada: en duda, no procesada o sin poder consultar el acuse.
final class DietWriteKept extends DietWriteOutcome {
  const DietWriteKept(super.write, {required this.message});
  final UserMessage message;
}

/// No se pudo guardar en el teléfono: no se envió nada.
final class DietWriteNotSaved extends DietWriteOutcome {
  const DietWriteNotSaved(super.write);
}

/// Texto cuando no se pudo guardar la intención antes de enviarla.
const UserMessage dietNotSavedMessage = UserMessage(
  title: 'No se pudo guardar la acción en el teléfono.',
  action:
      'No se envió nada. Intenta de nuevo; si continúa, reinicia la '
      'aplicación.',
);

class PendingDietWrites extends ChangeNotifier {
  PendingDietWrites({
    required this._store,
    DateTime Function()? clock,
    String Function()? newId,
  }) : _clock = clock ?? DateTime.now,
       _newId = newId ?? newOperationId;

  final PendingIntentStore _store;
  final DateTime Function() _clock;
  final String Function() _newId;

  final Map<String, List<DietWrite>> _byAccount = {};
  final Map<String, Future<void>> _loading = {};
  final Set<String> _loadFailed = {};
  final Set<String> _inFlight = {};
  final Map<String, Future<bool>> _saving = {};
  bool _disposed = false;

  static String _entry(String accountId) =>
      pendingIntentEntry(kind: 'diet_writes', accountId: accountId);

  /// Lee lo guardado de [accountId] una sola vez.
  Future<void> load(String accountId) =>
      _loading[accountId] ??= _read(accountId);

  Future<void> _read(String accountId) async {
    try {
      final raw = await _store.read(_entry(accountId));
      final writes = <DietWrite>[];
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            final write = DietWrite.fromJson(item, accountId: accountId);
            if (write != null) writes.add(write);
          }
        }
      }
      _byAccount[accountId] = writes;
      _loadFailed.remove(accountId);
    } on Object {
      // Sin poder leer no se sabe si hay escrituras en duda: no se permite
      // empezar otras hasta lograrlo.
      _loadFailed.add(accountId);
      _loading.remove(accountId);
    }
    _notify();
  }

  bool isLoaded(String accountId) => _byAccount.containsKey(accountId);

  bool loadFailed(String accountId) => _loadFailed.contains(accountId);

  /// Escrituras conservadas de [accountId] en [ranchId], en orden de envío.
  List<DietWrite> pendingFor(String accountId, String ranchId) => [
    for (final write in _byAccount[accountId] ?? const <DietWrite>[])
      if (write.ranchId == ranchId) write,
  ];

  DietWrite? forTarget(String accountId, String ranchId, String target) {
    for (final write in pendingFor(accountId, ranchId)) {
      if (write.target == target) return write;
    }
    return null;
  }

  bool isInFlight(String operationId) => _inFlight.contains(operationId);

  /// Registra y envía una escritura nueva con un identificador nuevo.
  ///
  /// Solo se llama con la cuenta cargada y sin otra escritura conservada
  /// para [target]: lo contrario es un error de programación.
  Future<DietWriteOutcome> submit({
    required DietService service,
    required String accountId,
    required String ranchId,
    required DietWriteKind kind,
    required String target,
    required String label,
    required String path,
    required Map<String, Object?> content,
  }) async {
    if (!isLoaded(accountId)) {
      throw StateError('Las escrituras de la cuenta no están cargadas.');
    }
    if (forTarget(accountId, ranchId, target) != null) {
      throw StateError('Ya hay una escritura conservada para ese destino.');
    }
    final operationId = _newId();
    final write = DietWrite(
      operationId: operationId,
      kind: kind,
      accountId: accountId,
      ranchId: ranchId,
      target: target,
      label: label,
      path: path,
      body: Map.unmodifiable({'operation_id': operationId, ...content}),
      firstSentAt: _clock().toUtc(),
      state: DietWriteState.sending,
    );
    // Se agrega en memoria antes de cualquier espera: otra escritura de la
    // misma cuenta no puede perderla ni tomar el mismo destino.
    _byAccount[accountId] = [...?_byAccount[accountId], write];
    _notify();
    if (!await _save(accountId)) {
      _byAccount[accountId] = [
        for (final item in _byAccount[accountId] ?? const <DietWrite>[])
          if (item.operationId != operationId) item,
      ];
      await _save(accountId);
      _notify();
      return DietWriteNotSaved(write);
    }
    return _send(service, write);
  }

  /// Reintenta [write] con el mismo identificador y contenido. Si alguna
  /// vez estuvo en duda, consulta antes su acuse.
  Future<DietWriteOutcome> retry(DietService service, DietWrite write) async {
    final current = _find(write);
    if (current == null || _inFlight.contains(current.operationId)) {
      return DietWriteKept(
        current ?? write,
        message: const UserMessage(
          title: 'Esta acción ya se está enviando.',
          action: 'Espera el resultado.',
        ),
      );
    }
    // Solo una escritura que el servidor dijo no haber procesado, y que
    // nunca estuvo en duda, se reenvía sin consultar; `sending` sin envío en
    // curso también se trata como en duda.
    if (!current.everInDoubt && current.state == DietWriteState.notProcessed) {
      return _send(service, current);
    }
    _inFlight.add(current.operationId);
    _notify();
    final ReceiptLookupResult lookup;
    try {
      lookup = await service.lookup(current.operationId);
    } finally {
      _inFlight.remove(current.operationId);
    }
    switch (lookup) {
      case ReceiptFound(:final receipt, :final error):
        await _remove(current);
        return switch (receipt.status) {
          ApiReceiptStatus.confirmed || ApiReceiptStatus.evidencePending =>
            DietWriteApplied(current, receipt: receipt),
          ApiReceiptStatus.underReview => DietWriteUnderReview(current),
          ApiReceiptStatus.conflict ||
          ApiReceiptStatus.rejected => DietWriteRefused(
            current,
            message: error == null
                ? describeErrorCode('')
                : describeErrorCode(error.code),
            details: error?.details ?? const [],
            serverMessage: error?.message,
          ),
        };
      case ReceiptAbsent():
        // 404: el mismo identificador y el mismo contenido, protegidos por
        // la unicidad central del servidor.
        return _send(service, current);
      case ReceiptLookupFailed(:final message, :final supportReference):
        final kept = current.copyWith(
          lastMessage: message,
          supportReference: supportReference,
        );
        await _replace(kept);
        return DietWriteKept(kept, message: message);
    }
  }

  Future<DietWriteOutcome> _send(DietService service, DietWrite write) async {
    _inFlight.add(write.operationId);
    _notify();
    final DietSendResult result;
    try {
      result = await service.send(
        path: write.path,
        body: write.body,
        operationId: write.operationId,
      );
    } on Object {
      _inFlight.remove(write.operationId);
      final kept = write.copyWith(
        state: DietWriteState.inDoubt,
        everInDoubt: true,
        lastMessage: _unknownMessage,
      );
      await _replace(kept);
      return DietWriteKept(kept, message: _unknownMessage);
    }
    _inFlight.remove(write.operationId);
    switch (result) {
      case DietSendAccepted(:final data):
        await _remove(write);
        return DietWriteApplied(write, data: data);
      case DietSendUnderReview():
        await _remove(write);
        return DietWriteUnderReview(write);
      case DietSendIdempotencyConflict(:final message, :final supportReference)
          when write.everInDoubt:
        // Sobre un reenvío no dice qué pasó con el primer envío: se conserva
        // en duda y el siguiente reintento consulta su acuse.
        final kept = write.copyWith(
          state: DietWriteState.inDoubt,
          lastMessage: message,
          supportReference: supportReference,
        );
        await _replace(kept);
        return DietWriteKept(kept, message: message);
      case DietSendIdempotencyConflict(:final message, :final supportReference):
        // El primer envío con este identificador conserva su resultado.
        await _remove(write);
        return DietWriteRefused(
          write,
          message: message,
          supportReference: supportReference,
        );
      case DietSendRejected(
            :final message,
            :final details,
            :final serverMessage,
            :final supportReference,
          )
          when !write.everInDoubt:
        await _remove(write);
        return DietWriteRefused(
          write,
          message: message,
          details: details,
          serverMessage: serverMessage,
          supportReference: supportReference,
        );
      case DietSendRejected(:final message, :final supportReference):
        // Sobre una escritura en duda, el rechazo habla del reenvío; el
        // primer envío pudo aplicarse. Sigue en duda.
        final kept = write.copyWith(
          state: DietWriteState.inDoubt,
          lastMessage: message,
          supportReference: supportReference,
        );
        await _replace(kept);
        return DietWriteKept(kept, message: message);
      case DietSendNotProcessed(:final message, :final supportReference):
        final kept = write.copyWith(
          state: write.everInDoubt
              ? DietWriteState.inDoubt
              : DietWriteState.notProcessed,
          lastMessage: message,
          supportReference: supportReference,
        );
        await _replace(kept);
        return DietWriteKept(kept, message: message);
      case DietSendUnknown(:final message, :final supportReference):
        final kept = write.copyWith(
          state: DietWriteState.inDoubt,
          everInDoubt: true,
          lastMessage: message,
          supportReference: supportReference,
        );
        await _replace(kept);
        return DietWriteKept(kept, message: message);
    }
  }

  DietWrite? _find(DietWrite write) {
    for (final item in _byAccount[write.accountId] ?? const <DietWrite>[]) {
      if (item.operationId == write.operationId) return item;
    }
    return null;
  }

  Future<void> _replace(DietWrite write) async {
    final list = [
      for (final item in _byAccount[write.accountId] ?? const <DietWrite>[])
        item.operationId == write.operationId ? write : item,
    ];
    _byAccount[write.accountId] = list;
    // Si no se puede guardar, en memoria sigue conservada; lo guardado
    // antes también la conserva (en duda al volver a leerla).
    await _save(write.accountId);
    _notify();
  }

  Future<void> _remove(DietWrite write) async {
    final list = [
      for (final item in _byAccount[write.accountId] ?? const <DietWrite>[])
        if (item.operationId != write.operationId) item,
    ];
    _byAccount[write.accountId] = list;
    // Si no se puede borrar, al volver a leerla aparece en duda y su
    // reintento consulta el acuse: no se aplica dos veces.
    await _save(write.accountId);
    _notify();
  }

  /// Guarda lo que hay en memoria para [accountId]. Los guardados de una
  /// cuenta van en fila: cada uno escribe el estado vigente al ejecutarse,
  /// así uno viejo nunca pisa a uno nuevo.
  Future<bool> _save(String accountId) {
    final next = (_saving[accountId] ?? Future<bool>.value(true)).then(
      (_) => _write(accountId, _byAccount[accountId] ?? const []),
    );
    _saving[accountId] = next;
    return next;
  }

  Future<bool> _write(String accountId, List<DietWrite> list) async {
    try {
      if (list.isEmpty) {
        await _store.delete(_entry(accountId));
      } else {
        await _store.write(
          _entry(accountId),
          jsonEncode([for (final write in list) write.toJson()]),
        );
      }
      return true;
    } on Object {
      return false;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  static const UserMessage _unknownMessage = UserMessage(
    title: 'No se sabe si el servidor recibió la acción.',
    action: 'Usa «Reintentar»: primero se consulta si llegó.',
  );
}

/// Escrituras de nutrición conservadas, disponibles para las pantallas.
class PendingDietWritesScope extends InheritedNotifier<PendingDietWrites> {
  const PendingDietWritesScope({
    super.key,
    required PendingDietWrites writes,
    required super.child,
  }) : super(notifier: writes);

  static PendingDietWrites? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PendingDietWritesScope>()
      ?.notifier;
}
