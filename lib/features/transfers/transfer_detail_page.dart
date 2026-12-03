/// Detalle de una transferencia del rancho activo y acciones de cada parte
/// (MOB-037, DOC-002 1.6.9 y REGLAS 7.4).
///
/// - Origen: un dueño con la concesión de confirmar revisa y confirma un
///   borrador, o cancela un borrador o una propuesta pendiente.
/// - Destino: un dueño con esa concesión revisa y acepta el lote completo,
///   o lo rechaza.
///
/// Cada parte ve solo lo que el servidor le entrega; del otro rancho solo
/// se muestra su nombre si la cuenta también está vinculada a él.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../session/session_models.dart';
import '../../ui/status_views.dart';
import '../animals/animal_fields.dart' show reasonProblem;
import '../animals/animal_service.dart';
import 'pending_transfer_writes.dart';
import 'transfer_decision_pages.dart';
import 'transfer_grants.dart';
import 'transfer_models.dart';
import 'transfer_service.dart';
import 'transfer_texts.dart';
import 'transfers_page.dart' show transferRanchName, transferResultNotice;

class TransferDetailPage extends StatelessWidget {
  const TransferDetailPage({super.key, required this.transferId, this.now});

  final String transferId;

  /// Reloj para las pruebas; por omisión, el del teléfono.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
    final scope = TransferScope.maybeOf(context);
    final membership = session is ActiveSession
        ? session.activeMembership
        : null;
    final Widget body;
    if (session is! ActiveSession ||
        membership == null ||
        scope == null ||
        scope.service == null ||
        !canConsultTransfers(membership)) {
      body = ListView(
        padding: const EdgeInsets.all(20),
        children: const [
          StatusPanel(
            kind: StatusKind.info,
            title: 'No puedes consultar esta transferencia.',
            message:
                'Se necesita un rancho activo con permiso de movimientos y '
                'conexión con el servidor de OviApp.',
          ),
        ],
      );
    } else {
      body = _DetailBody(
        key: ValueKey(
          '${session.account.id}\u0000${membership.ranch.id}\u0000$transferId',
        ),
        session: session,
        membership: membership,
        service: scope.service!,
        writes: scope.writes,
        animals: AnimalServiceScope.maybeOf(context),
        transferId: transferId,
        now: now ?? DateTime.now,
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Transferencia')),
      body: SafeArea(child: body),
    );
  }
}

class _DetailBody extends StatefulWidget {
  const _DetailBody({
    super.key,
    required this.session,
    required this.membership,
    required this.service,
    required this.writes,
    required this.animals,
    required this.transferId,
    required this.now,
  });

  final ActiveSession session;
  final RanchMembership membership;
  final TransferService service;
  final PendingTransferWrites writes;
  final AnimalService? animals;
  final String transferId;
  final DateTime Function() now;

  @override
  State<_DetailBody> createState() => _DetailBodyState();
}

class _DetailBodyState extends State<_DetailBody> {
  TransferRecord? _record;
  TransferDetailFailed? _failure;
  bool _loading = false;
  bool _acting = false;

  /// Folio en este rancho de cada animal, solo del lado del origen.
  final Map<String, String> _ownFolios = {};
  ({StatusKind kind, String title, String message, String? reference})? _notice;

  String get _accountId => widget.session.account.id;
  String get _ranchId => widget.membership.ranch.id;

  @override
  void initState() {
    super.initState();
    widget.writes.addListener(_changed);
    unawaited(widget.writes.restore(_accountId, _ranchId));
    unawaited(_load());
  }

  @override
  void dispose() {
    widget.writes.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final result = await widget.service.fetchTransfer(
      ranchId: _ranchId,
      transferId: widget.transferId,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      switch (result) {
        case TransferDetailLoaded(:final transfer):
          _record = transfer;
          _failure = null;
        case TransferDetailFailed():
          _failure = result;
      }
    });
    final record = _record;
    final animals = widget.animals;
    if (record != null && record.isOrigin(_ranchId) && animals != null) {
      for (final id in record.animalIds) {
        if (_ownFolios.containsKey(id)) continue;
        final detail = await animals.fetchAnimal(
          ranchId: _ranchId,
          animalId: id,
        );
        if (!mounted) return;
        if (detail is AnimalDetailLoaded) {
          setState(() => _ownFolios[id] = detail.animal.folio);
        }
      }
    }
  }

  String _animalLabel(TransferRecord record, int index) {
    final id = record.animalIds[index];
    final folio = _ownFolios[id] ?? record.animalLabels[id];
    return folio == null
        ? 'Animal ${index + 1} de ${record.animalIds.length}'
        : 'Folio $folio';
  }

  bool _expired(TransferRecord record) {
    final expires = record.expiresAt;
    return record.status == TransferStatus.expired ||
        (expires != null && widget.now().toUtc().isAfter(expires));
  }

  Future<String?> _askReason(String title, String confirmLabel) =>
      showDialog<String>(
        context: context,
        builder: (context) =>
            _ReasonDialog(title: title, confirmLabel: confirmLabel),
      );

  Future<void> _act(TransferWrite write) async {
    if (_acting || !widget.writes.canStart(_accountId, _ranchId)) return;
    setState(() => _acting = true);
    final result = await widget.writes.start(
      widget.service,
      accountId: _accountId,
      ranchId: _ranchId,
      write: write,
    );
    if (!mounted) return;
    setState(() {
      _acting = false;
      _notice = transferResultNotice(result);
    });
    if (result is TransferWriteDone || result is TransferWriteConflict) {
      unawaited(_load());
    }
  }

  Future<void> _cancel(TransferRecord record) async {
    final reason = await _askReason(
      'Cancelar la transferencia',
      'Cancelar transferencia',
    );
    if (reason == null || !mounted) return;
    await _act(
      TransferCancellation(
        id: record.id,
        baseVersion: record.version,
        reason: reason,
      ),
    );
  }

  Future<void> _reject(TransferRecord record) async {
    final reason = await _askReason(
      'Rechazar la transferencia',
      'Rechazar transferencia',
    );
    if (reason == null || !mounted) return;
    await _act(
      TransferRejection(
        id: record.id,
        baseVersion: record.version,
        reason: reason,
      ),
    );
  }

  Future<void> _openDecision(Widget page) async {
    final result = await Navigator.of(context)
        .push<TransferWriteResult>(MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;
    if (result != null) {
      setState(() => _notice = transferResultNotice(result));
    }
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final record = _record;
    final failure = _failure;
    final notice = _notice;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        if (notice != null) ...[
          StatusPanel(
            kind: notice.kind,
            title: notice.title,
            message: notice.message,
            supportReference: notice.reference,
            liveRegion: true,
            actionLabel: 'Entendido',
            actionIcon: Icons.check,
            onAction: () => setState(() => _notice = null),
          ),
          const SizedBox(height: 16),
        ],
        if (_loading && record == null)
          const LoadingView(label: 'Consultando la transferencia…')
        else if (failure != null && record == null)
          StatusPanel(
            kind: StatusKind.error,
            title: failure.message.title,
            message: failure.message.action,
            supportReference: failure.supportReference,
            actionLabel: 'Intentar de nuevo',
            actionIcon: Icons.refresh,
            onAction: () => unawaited(_load()),
          )
        else if (record != null)
          ..._details(context, record),
      ],
    );
  }

  List<Widget> _details(BuildContext context, TransferRecord record) {
    final origin = record.isOrigin(_ranchId);
    final owner = canDecideAsOwner(widget.membership);
    final canStart = widget.writes.canStart(_accountId, _ranchId);
    final expired = _expired(record);
    final status = record.status;
    final open =
        status == TransferStatus.draft ||
        status == TransferStatus.pendingAcceptance;

    final actions = <Widget>[];
    if (owner && origin && status == TransferStatus.draft) {
      actions.add(
        FilledButton.icon(
          onPressed: !canStart || _acting || !record.alertsKnown
              ? null
              : () => unawaited(
                  _openDecision(ConfirmTransferPage(record: record)),
                ),
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Revisar y confirmar'),
        ),
      );
    }
    if (owner && origin && open) {
      actions.add(
        OutlinedButton.icon(
          onPressed: !canStart || _acting
              ? null
              : () => unawaited(_cancel(record)),
          style: OutlinedButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          icon: const Icon(Icons.cancel_outlined),
          label: const Text('Cancelar transferencia'),
        ),
      );
    }
    if (owner &&
        !origin &&
        status == TransferStatus.pendingAcceptance &&
        !expired) {
      actions.add(
        FilledButton.icon(
          onPressed:
              !canStart ||
                  _acting ||
                  !record.alertsKnown ||
                  record.proposedVersions == null
              ? null
              : () => unawaited(
                  _openDecision(
                    AcceptTransferPage(record: record, now: widget.now),
                  ),
                ),
          icon: const Icon(Icons.how_to_reg_outlined),
          label: const Text('Revisar y aceptar'),
        ),
      );
      actions.add(
        OutlinedButton.icon(
          onPressed: !canStart || _acting
              ? null
              : () => unawaited(_reject(record)),
          style: OutlinedButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          icon: const Icon(Icons.block),
          label: const Text('Rechazar transferencia'),
        ),
      );
    }

    final alerts = record.alerts;
    return [
      SectionHeading(record.status.label, large: true),
      const SizedBox(height: 8),
      Text(
        origin
            ? 'Sale de ${widget.membership.ranch.name} hacia '
                  '${transferRanchName(widget.session, record.destinationRanchId)}.'
            : 'Llega a ${widget.membership.ranch.name} desde '
                  '${transferRanchName(widget.session, record.originRanchId)}.',
      ),
      if (record.deliveryDate != null)
        Text(
          status == TransferStatus.accepted
              ? 'Entrega: ${formatTransferDate(record.deliveryDate!)}'
              : 'Entrega propuesta: ${formatTransferDate(record.deliveryDate!)}',
        ),
      if (record.expiresAt != null &&
          status == TransferStatus.pendingAcceptance)
        Text(
          expired
              ? 'La propuesta venció el ${formatTransferInstant(record.expiresAt!)}.'
              : 'Vence el ${formatTransferInstant(record.expiresAt!)} si no se '
                    'acepta.',
        ),
      if (record.reason != null && record.reason!.isNotEmpty)
        Text('Motivo: ${record.reason}'),
      const SizedBox(height: 16),
      SectionHeading(
        record.animalIds.length == 1
            ? '1 animal'
            : '${record.animalIds.length} animales',
      ),
      for (var i = 0; i < record.animalIds.length; i++) ...[
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.pets),
          title: Text(_animalLabel(record, i)),
          subtitle: () {
            final folio = record.destinationFolios
                .where((f) => f.animalId == record.animalIds[i])
                .firstOrNull;
            return folio == null
                ? null
                : Text('Folio en el destino: ${folio.folio}');
          }(),
        ),
      ],
      const SizedBox(height: 8),
      if (!record.alertsKnown)
        const StatusPanel(
          kind: StatusKind.warning,
          title: 'No se pudieron leer los avisos sanitarios de la propuesta.',
          message:
              'No se puede confirmar ni aceptar sin reconocerlos. Puede que '
              'la aplicación necesite actualizarse.',
        )
      else if (alerts != null && alerts.isNotEmpty) ...[
        const SectionHeading('Avisos sanitarios y documentación'),
        for (final alert in alerts)
          ListTile(
            leading: const Icon(Icons.warning_amber_outlined),
            title: Text(alert.message ?? 'Aviso sin descripción.'),
          ),
      ],
      const SizedBox(height: 8),
      if (open) ...[
        const StatusPanel(
          kind: StatusKind.info,
          title: 'Nada cambia de rancho hasta la aceptación.',
          message: pendingKeepsInventoryText,
        ),
        const SizedBox(height: 16),
      ],
      if (!origin &&
          status == TransferStatus.pendingAcceptance &&
          !expired) ...[
        if (record.proposedVersions == null)
          const StatusPanel(
            kind: StatusKind.warning,
            title: 'No se puede aceptar: faltan datos de la propuesta.',
            message:
                'Intenta más tarde. Si continúa, avisa a soporte: puede que '
                'la aplicación necesite actualizarse.',
          ),
        const Text(wholeLotText),
        const SizedBox(height: 16),
      ],
      if (!canStart && actions.isNotEmpty) ...[
        const Text(
          'Hay una operación de transferencia de este rancho sin resultado. '
          'Resuélvela en «Transferencias» antes de otra acción.',
        ),
        const SizedBox(height: 8),
      ],
      for (final action in actions) ...[action, const SizedBox(height: 8)],
      const ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text('Qué historial se comparte'),
        children: [Text(historyLimitsText)],
      ),
      const ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text('Alcance de la transferencia'),
        children: [Text(sanitaryNoticeText)],
      ),
    ];
  }
}

/// Pide un motivo de 10 a 1,000 caracteres (tipo Motivo). Devuelve el texto
/// o `null` si se cierra sin confirmar.
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title, required this.confirmLabel});

  final String title;
  final String confirmLabel;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final TextEditingController _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _reason,
        minLines: 2,
        maxLines: 5,
        autofocus: true,
        decoration: InputDecoration(
          labelText: 'Motivo',
          helperText: 'De 10 a 1,000 caracteres.',
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Volver'),
        ),
        FilledButton(
          onPressed: () {
            final problem = reasonProblem(_reason.text);
            if (problem != null) {
              setState(() => _error = problem);
              return;
            }
            Navigator.of(context).pop(_reason.text.trim());
          },
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
