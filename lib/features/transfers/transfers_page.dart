/// Entrada y lista de transferencias del rancho activo (MOB-037).
///
/// Muestra las que salen y las que llegan al rancho activo, cada una con
/// solo lo que el contrato deja ver a esa parte, y la escritura sin
/// resultado de la cuenta en ese rancho, si la hay. Nunca muestra lo de otra
/// cuenta ni lo de otro rancho.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../session/session_models.dart';
import '../../ui/status_views.dart';
import 'pending_transfer_writes.dart';
import 'prepare_transfer_page.dart';
import 'transfer_detail_page.dart';
import 'transfer_grants.dart';
import 'transfer_models.dart';
import 'transfer_service.dart';
import 'transfer_texts.dart';

/// Nombre de un rancho si la cuenta está vinculada a él; si no, un texto
/// genérico: la aplicación no consulta datos de ranchos ajenos.
String transferRanchName(ActiveSession session, String ranchId) {
  for (final membership in session.memberships) {
    if (membership.ranch.id == ranchId) return membership.ranch.name;
  }
  return 'otro rancho';
}

/// Acceso «Transferencias entre ranchos». Solo se dibuja con una concesión
/// de movimientos en el rancho activo o con una escritura sin resultado de
/// la cuenta en ese rancho.
class TransfersEntryButton extends StatefulWidget {
  const TransfersEntryButton({super.key});

  @override
  State<TransfersEntryButton> createState() => _TransfersEntryButtonState();
}

class _TransfersEntryButtonState extends State<TransfersEntryButton> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Lee lo guardado para que una operación sin resultado de un proceso
    // anterior siga teniendo acceso aunque la cuenta ya no tenga la
    // concesión.
    final session = SessionScope.of(context).state;
    final scope = TransferScope.maybeOf(context);
    final ranch = session is ActiveSession ? session.activeMembership : null;
    if (session is ActiveSession && scope != null && ranch != null) {
      unawaited(scope.writes.restore(session.account.id, ranch.ranch.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
    final scope = TransferScope.maybeOf(context);
    if (session is! ActiveSession || scope == null) {
      return const SizedBox.shrink();
    }
    final membership = session.activeMembership;
    if (membership == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: scope.writes,
      builder: (context, _) {
        final pending = scope.writes.pendingFor(
          session.account.id,
          membership.ranch.id,
        );
        final canUse = scope.service != null && canConsultTransfers(membership);
        if (!canUse && pending == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const TransfersPage()),
            ),
            icon: const Icon(Icons.swap_horiz),
            label: const Text(transfersEntryLabel),
          ),
        );
      },
    );
  }
}

class TransfersPage extends StatelessWidget {
  const TransfersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
    final scope = TransferScope.maybeOf(context);
    Widget info(String title, String message) => ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        StatusPanel(kind: StatusKind.info, title: title, message: message),
      ],
    );
    final Widget body;
    if (session is! ActiveSession || session.activeMembership == null) {
      body = info(
        'No hay un rancho activo.',
        'Elige el rancho con el que vas a trabajar en «Cuenta y rancho».',
      );
    } else if (scope == null) {
      body = info(
        'Las transferencias no están disponibles.',
        'Esta versión no tiene configurado el servidor de OviApp.',
      );
    } else {
      final membership = session.activeMembership!;
      body = _TransfersBody(
        key: ValueKey('${session.account.id}\u0000${membership.ranch.id}'),
        session: session,
        membership: membership,
        service: scope.service,
        writes: scope.writes,
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text(transfersTitle)),
      body: SafeArea(child: body),
    );
  }
}

class _TransfersBody extends StatefulWidget {
  const _TransfersBody({
    super.key,
    required this.session,
    required this.membership,
    required this.service,
    required this.writes,
  });

  final ActiveSession session;
  final RanchMembership membership;
  final TransferService? service;
  final PendingTransferWrites writes;

  @override
  State<_TransfersBody> createState() => _TransfersBodyState();
}

class _ListState {
  final List<TransferRecord> items = [];
  bool loading = false;
  bool hasNext = false;
  int page = 0;
  TransferListFailed? failure;
}

class _TransfersBodyState extends State<_TransfersBody> {
  final Map<TransferDirection, _ListState> _lists = {
    TransferDirection.outgoing: _ListState(),
    TransferDirection.incoming: _ListState(),
  };
  ({StatusKind kind, String title, String message, String? reference})? _notice;

  String get _accountId => widget.session.account.id;
  String get _ranchId => widget.membership.ranch.id;

  @override
  void initState() {
    super.initState();
    widget.writes.addListener(_changed);
    unawaited(widget.writes.restore(_accountId, _ranchId));
    _reload();
  }

  @override
  void dispose() {
    widget.writes.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Cambia con cada recarga: una respuesta de una carga anterior se
  /// descarta en lugar de mezclarse con la lista nueva.
  int _generation = 0;

  void _reload() {
    if (!canConsultTransfers(widget.membership) || widget.service == null) {
      return;
    }
    _generation++;
    for (final direction in TransferDirection.values) {
      final list = _lists[direction]!;
      list
        ..items.clear()
        ..page = 0
        ..hasNext = false
        ..failure = null
        ..loading = false;
      unawaited(_loadMore(direction));
    }
  }

  Future<void> _loadMore(TransferDirection direction) async {
    final service = widget.service;
    final list = _lists[direction]!;
    if (service == null || list.loading) return;
    final generation = _generation;
    setState(() => list.loading = true);
    final result = await service.listTransfers(
      ranchId: _ranchId,
      direction: direction,
      page: list.page + 1,
    );
    if (!mounted || generation != _generation) return;
    setState(() {
      list.loading = false;
      switch (result) {
        case TransferListLoaded(:final transfers, :final hasNext):
          list.items.addAll(transfers);
          list.page++;
          list.hasNext = hasNext;
          list.failure = null;
        case TransferListFailed():
          list.failure = result;
      }
    });
  }

  Future<void> _retryPending() async {
    final service = widget.service;
    if (service == null ||
        widget.writes.pendingFor(_accountId, _ranchId) == null ||
        widget.writes.inFlightFor(_accountId, _ranchId) != null) {
      return;
    }
    final result = await widget.writes.retry(
      service,
      accountId: _accountId,
      ranchId: _ranchId,
    );
    if (!mounted) return;
    setState(() => _notice = transferResultNotice(result));
    if (result is TransferWriteDone) _reload();
  }

  Future<void> _prepare() async {
    final done = await Navigator.of(context).push<TransferWriteResult>(
      MaterialPageRoute(builder: (_) => const PrepareTransferPage()),
    );
    if (!mounted || done == null) return;
    setState(() => _notice = transferResultNotice(done));
    _reload();
  }

  Future<void> _open(TransferRecord record) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => TransferDetailPage(transferId: record.id),
      ),
    );
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final writes = widget.writes;
    final pending = writes.pendingFor(_accountId, _ranchId);
    final inFlight = writes.inFlightFor(_accountId, _ranchId) != null;
    final restore = writes.restoreStateFor(_accountId, _ranchId);
    final notice = _notice;
    final consult = canConsultTransfers(widget.membership);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        SectionHeading(
          'Transferencias de ${widget.membership.ranch.name}',
          large: true,
        ),
        const SizedBox(height: 16),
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
        if (restore == TransferRestoreState.failed) ...[
          StatusPanel(
            kind: StatusKind.error,
            title: 'No se pudo leer lo guardado en este teléfono.',
            message:
                'Puede haber una operación de transferencia sin resultado. '
                'Mientras no se lea, no se puede empezar otra.',
            actionLabel: 'Volver a leer',
            actionIcon: Icons.refresh,
            onAction: () =>
                unawaited(widget.writes.restore(_accountId, _ranchId)),
          ),
          const SizedBox(height: 16),
        ],
        if (pending != null) ...[
          StatusPanel(
            kind: StatusKind.warning,
            title: _sentence(
              '${transferWriteNoun(pending.write)} no tiene resultado '
              'confirmado.',
            ),
            message: pending.inDoubt
                ? 'No se sabe si el servidor la recibió. Al consultar, '
                      'primero se pregunta por su resultado; solo si el '
                      'servidor no la tiene se vuelve a enviar la misma, '
                      'sin repetir la acción.'
                : 'El servidor no la procesó. Puedes volver a enviar la '
                      'misma operación.',
            actionLabel: inFlight ? null : 'Consultar y reintentar',
            actionIcon: Icons.refresh,
            onAction: inFlight || widget.service == null
                ? null
                : () => unawaited(_retryPending()),
          ),
          const SizedBox(height: 16),
        ],
        const StatusPanel(
          kind: StatusKind.info,
          title: 'Nada cambia de rancho hasta la aceptación.',
          message: pendingKeepsInventoryText,
        ),
        const SizedBox(height: 16),
        if (canPrepareTransfer(widget.membership) &&
            widget.service != null) ...[
          FilledButton.icon(
            onPressed: writes.canStart(_accountId, _ranchId)
                ? () => unawaited(_prepare())
                : null,
            icon: const Icon(Icons.add),
            label: const Text(prepareTransferLabel),
          ),
          if (!writes.canStart(_accountId, _ranchId))
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Resuelve primero la operación sin resultado de este rancho.',
              ),
            ),
          const SizedBox(height: 16),
        ],
        if (!consult)
          const StatusPanel(
            kind: StatusKind.info,
            title: 'Tu cuenta no consulta transferencias en este rancho.',
            message:
                'Si lo necesitas, pide al dueño del rancho el permiso de '
                'movimientos.',
          )
        else ...[
          _section(TransferDirection.outgoing),
          const SizedBox(height: 24),
          _section(TransferDirection.incoming),
        ],
      ],
    );
  }

  Widget _section(TransferDirection direction) {
    final list = _lists[direction]!;
    final failure = list.failure;
    final outgoing = direction == TransferDirection.outgoing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(outgoing ? outgoingSectionTitle : incomingSectionTitle),
        const SizedBox(height: 8),
        for (final record in list.items)
          Card(
            child: ListTile(
              title: Text(
                '${_animalCount(record.animalIds.length)} · '
                '${record.status.label}',
              ),
              subtitle: Text(
                [
                  outgoing
                      ? 'Hacia ${transferRanchName(widget.session, record.destinationRanchId)}'
                      : 'Desde ${transferRanchName(widget.session, record.originRanchId)}',
                  if (record.deliveryDate != null)
                    'Entrega: ${formatTransferDate(record.deliveryDate!)}',
                ].join('\n'),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => unawaited(_open(record)),
            ),
          ),
        if (list.loading)
          const LoadingView(label: 'Consultando transferencias…')
        else if (failure != null)
          StatusPanel(
            kind: StatusKind.error,
            title: failure.message.title,
            message: failure.message.action,
            supportReference: failure.supportReference,
            actionLabel: 'Intentar de nuevo',
            actionIcon: Icons.refresh,
            onAction: () => unawaited(_loadMore(direction)),
          )
        else if (list.items.isEmpty)
          Text(
            outgoing
                ? 'No hay transferencias que salgan de este rancho.'
                : 'No hay transferencias que lleguen a este rancho.',
          )
        else if (list.hasNext)
          TextButton(
            onPressed: () => unawaited(_loadMore(direction)),
            child: const Text('Ver más'),
          ),
      ],
    );
  }
}

String _sentence(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

String _animalCount(int count) => count == 1 ? '1 animal' : '$count animales';

/// Aviso para el resultado de una escritura.
({StatusKind kind, String title, String message, String? reference})
transferResultNotice(TransferWriteResult result) => switch (result) {
  TransferWriteDone() => (
    kind: StatusKind.success,
    title: 'El servidor registró la operación.',
    message: 'Revisa el estado actual de la transferencia en la lista.',
    reference: null,
  ),
  TransferWriteRejected(
    :final message,
    :final details,
    :final supportReference,
  ) =>
    (
      kind: StatusKind.error,
      title: message.title,
      message: [
        message.action,
        for (final detail in details) detail.message,
      ].join('\n'),
      reference: supportReference,
    ),
  TransferWriteConflict(:final message, :final supportReference) => (
    kind: StatusKind.warning,
    title: message.title,
    message: message.action,
    reference: supportReference,
  ),
  TransferWriteFailed(:final message, :final kind, :final supportReference) => (
    kind:
        kind == TransferFailureKind.outcomeUnknown ||
            kind == TransferFailureKind.resultUnavailable
        ? StatusKind.warning
        : StatusKind.error,
    title: message.title,
    message: kind == TransferFailureKind.outcomeUnknown
        ? '${message.action} La operación quedó guardada sin resultado; '
              'consúltala antes de intentar otra.'
        : message.action,
    reference: supportReference,
  ),
};
