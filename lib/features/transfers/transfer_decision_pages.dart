/// Revisión y decisión de los dueños (MOB-037, REGLAS 7.4 y DOC-002
/// 1.6.9):
///
/// - [ConfirmTransferPage]: el dueño del origen revisa el lote con el
///   estado actual de cada animal en su rancho, reconoce uno por uno los
///   avisos y confirma. La propuesta queda Pendiente de aceptación; no saca
///   animales.
/// - [AcceptTransferPage]: el dueño del destino escribe el folio que cada
///   animal tendrá en su rancho, la fecha de entrega acordada (no futura),
///   reconoce los avisos y acepta el lote completo, de forma atómica.
///
/// Nada viene marcado ni escrito de antemano. Antes de enviar se muestra un
/// resumen y se pide confirmación (REQUERIMIENTOS, «Usabilidad»).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../session/session_models.dart';
import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';
import '../animals/animal_fields.dart' show pastDateProblem, CalendarDate;
import '../animals/animal_models.dart';
import '../animals/animal_service.dart';
import 'pending_transfer_writes.dart';
import 'transfer_grants.dart';
import 'transfer_models.dart';
import 'transfer_service.dart';
import 'transfer_texts.dart';
import 'transfers_page.dart' show transferRanchName, transferResultNotice;

/// Lo que las dos pantallas necesitan del contexto, o `null` si la cuenta
/// ya no puede decidir en el rancho activo.
({
  ActiveSession session,
  RanchMembership membership,
  TransferService service,
  PendingTransferWrites writes,
})?
_decisionContext(BuildContext context) {
  final session = SessionScope.of(context).state;
  final scope = TransferScope.maybeOf(context);
  if (session is! ActiveSession || scope == null) return null;
  final membership = session.activeMembership;
  final service = scope.service;
  if (membership == null || service == null || !canDecideAsOwner(membership)) {
    return null;
  }
  return (
    session: session,
    membership: membership,
    service: service,
    writes: scope.writes,
  );
}

Widget _unavailable(String title) => Scaffold(
  appBar: AppBar(title: Text(title)),
  body: const SafeArea(
    child: Padding(
      padding: EdgeInsets.all(20),
      child: StatusPanel(
        kind: StatusKind.info,
        title: 'Esta acción no está disponible.',
        message:
            'Solo un dueño del rancho con permiso para confirmar movimientos '
            'puede hacerla, con conexión al servidor de OviApp.',
      ),
    ),
  ),
);

/// Casillas de reconocimiento, una por aviso, sin marcar.
class _AlertChecklist extends StatelessWidget {
  const _AlertChecklist({
    required this.alerts,
    required this.checked,
    required this.onChanged,
  });

  final List<TransferAlert> alerts;
  final Set<String> checked;
  final void Function(TransferAlert, bool) onChanged;

  @override
  Widget build(BuildContext context) {
    if (alerts.isEmpty) {
      return const Text('No hay avisos que reconocer.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Marca cada aviso para indicar que lo leíste. Reconocer no '
          'certifica que el animal esté libre de retiro.',
        ),
        for (final alert in alerts)
          CheckboxListTile(
            value: checked.contains(alert.id),
            onChanged: (value) => onChanged(alert, value ?? false),
            title: Text(alert.message ?? 'Aviso sin descripción.'),
            controlAffinity: ListTileControlAffinity.leading,
          ),
      ],
    );
  }
}

// --------------------------------------------------------------- confirmar

class ConfirmTransferPage extends StatelessWidget {
  const ConfirmTransferPage({super.key, required this.record});

  final TransferRecord record;

  @override
  Widget build(BuildContext context) {
    const title = 'Confirmar transferencia';
    final decision = _decisionContext(context);
    final animals = AnimalServiceScope.maybeOf(context);
    if (decision == null ||
        animals == null ||
        !record.isOrigin(decision.membership.ranch.id) ||
        record.status != TransferStatus.draft ||
        !record.alertsKnown) {
      return _unavailable(title);
    }
    return Scaffold(
      appBar: AppBar(title: const Text(title)),
      body: SafeArea(
        child: _ConfirmBody(
          key: ValueKey(
            '${decision.session.account.id}\u0000'
            '${decision.membership.ranch.id}\u0000${record.id}',
          ),
          record: record,
          session: decision.session,
          membership: decision.membership,
          service: decision.service,
          writes: decision.writes,
          animals: animals,
        ),
      ),
    );
  }
}

class _ConfirmBody extends StatefulWidget {
  const _ConfirmBody({
    super.key,
    required this.record,
    required this.session,
    required this.membership,
    required this.service,
    required this.writes,
    required this.animals,
  });

  final TransferRecord record;
  final ActiveSession session;
  final RanchMembership membership;
  final TransferService service;
  final PendingTransferWrites writes;
  final AnimalService animals;

  @override
  State<_ConfirmBody> createState() => _ConfirmBodyState();
}

class _ConfirmBodyState extends State<_ConfirmBody> {
  /// Estado actual de cada animal en este rancho, leído al abrir.
  final Map<String, AnimalRecord> _current = {};
  final Map<String, AnimalDetailFailed> _failed = {};
  bool _loading = true;
  final Set<String> _checked = {};
  bool _sending = false;

  String get _ranchId => widget.membership.ranch.id;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAnimals());
  }

  Future<void> _loadAnimals() async {
    setState(() {
      _loading = true;
      _failed.clear();
    });
    for (final id in widget.record.animalIds) {
      final result = await widget.animals.fetchAnimal(
        ranchId: _ranchId,
        animalId: id,
      );
      if (!mounted) return;
      switch (result) {
        case AnimalDetailLoaded(:final animal) when animal.id == id:
          _current[id] = animal;
        case AnimalDetailLoaded():
          break;
        case AnimalDetailFailed():
          _failed[id] = result;
      }
    }
    setState(() => _loading = false);
  }

  int? _proposedVersion(String animalId) => widget.record.proposedVersions
      ?.where((v) => v.animalId == animalId)
      .firstOrNull
      ?.version;

  bool get _allLoaded =>
      !_loading && _current.length == widget.record.animalIds.length;

  bool get _allActive => _current.values.every(
    (a) => InventoryState.fromCode(a.inventoryCode) == InventoryState.active,
  );

  List<TransferAlert> get _alerts => widget.record.alerts ?? const [];

  bool get _ready =>
      _allLoaded &&
      _allActive &&
      _alerts.every((a) => _checked.contains(a.id)) &&
      widget.writes.canStart(widget.session.account.id, _ranchId);

  Future<void> _confirm() async {
    final record = widget.record;
    final destination = transferRanchName(
      widget.session,
      record.destinationRanchId,
    );
    final count = record.animalIds.length;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Confirmar la transferencia?'),
        content: Text(
          'Se propondrá la transferencia de '
          '${count == 1 ? '1 animal' : '$count animales'} a $destination. '
          'Los animales siguen en tu inventario hasta que el dueño del '
          'destino la acepte; si no la acepta en 7 días, caduca.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted || !_ready || _sending) return;
    setState(() => _sending = true);
    final write = TransferConfirmation(
      id: record.id,
      baseVersion: record.version,
      versions: [
        for (final id in record.animalIds)
          TransferAnimalVersion(animalId: id, version: _current[id]!.version),
      ],
      acknowledged: _alerts,
    );
    final result = await widget.writes.start(
      widget.service,
      accountId: widget.session.account.id,
      ranchId: _ranchId,
      write: write,
    );
    if (!mounted) return;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    return _DecisionForm(
      action: FilledButton(
        onPressed: _ready && !_sending ? () => unawaited(_confirm()) : null,
        child: Text(_sending ? 'Enviando…' : 'Confirmar transferencia'),
      ),
      children: [
        SectionHeading(
          'Hacia ${transferRanchName(widget.session, record.destinationRanchId)}',
          large: true,
        ),
        if (record.deliveryDate != null)
          Text(
            'Entrega propuesta: ${formatTransferDate(record.deliveryDate!)}',
          ),
        const SizedBox(height: 16),
        const SectionHeading('Estado actual de los animales'),
        for (var i = 0; i < record.animalIds.length; i++)
          _animalTile(record.animalIds[i], i),
        if (_loading)
          const LoadingView(label: 'Consultando los animales…')
        else if (_failed.isNotEmpty)
          StatusPanel(
            kind: StatusKind.error,
            title: 'No se pudo consultar el estado de todos los animales.',
            message: 'Sin ese estado no se puede confirmar.',
            supportReference: _failed.values.first.supportReference,
            actionLabel: 'Intentar de nuevo',
            actionIcon: Icons.refresh,
            onAction: () => unawaited(_loadAnimals()),
          )
        else if (!_allActive)
          const StatusPanel(
            kind: StatusKind.warning,
            title: 'Hay animales que ya no están activos.',
            message:
                'No se puede confirmar este lote. Cancela la transferencia y '
                'prepara otra con los animales que sí se entregarán.',
          ),
        const SizedBox(height: 16),
        const SectionHeading('Avisos sanitarios y documentación'),
        _AlertChecklist(
          alerts: _alerts,
          checked: _checked,
          onChanged: (alert, value) => setState(() {
            value ? _checked.add(alert.id) : _checked.remove(alert.id);
          }),
        ),
        const SizedBox(height: 16),
        const StatusPanel(
          kind: StatusKind.info,
          title: 'La transferencia no es un trámite oficial',
          message: sanitaryNoticeText,
        ),
      ],
    );
  }

  Widget _animalTile(String id, int index) {
    final animal = _current[id];
    final proposed = _proposedVersion(id);
    if (animal == null) {
      return ListTile(
        leading: const Icon(Icons.pets),
        title: Text('Animal ${index + 1} de ${widget.record.animalIds.length}'),
        subtitle: Text(
          _failed.containsKey(id) ? 'No se pudo consultar.' : 'Consultando…',
        ),
      );
    }
    final state = InventoryState.fromCode(animal.inventoryCode);
    return ListTile(
      leading: const Icon(Icons.pets),
      title: Text('Folio ${animal.folio}'),
      subtitle: Text(
        [
          state?.label ?? 'Estado no reconocido',
          if (proposed != null && proposed != animal.version)
            'Su ficha cambió desde que se preparó el borrador.',
        ].join('\n'),
      ),
    );
  }
}

// ----------------------------------------------------------------- aceptar

class AcceptTransferPage extends StatelessWidget {
  const AcceptTransferPage({super.key, required this.record, this.now});

  final TransferRecord record;

  /// Reloj para las pruebas; por omisión, el del teléfono.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    const title = 'Aceptar transferencia';
    final decision = _decisionContext(context);
    if (decision == null ||
        !record.isDestination(decision.membership.ranch.id) ||
        record.status != TransferStatus.pendingAcceptance ||
        !record.alertsKnown ||
        record.proposedVersions == null) {
      return _unavailable(title);
    }
    return Scaffold(
      appBar: AppBar(title: const Text(title)),
      body: SafeArea(
        child: _AcceptBody(
          key: ValueKey(
            '${decision.session.account.id}\u0000'
            '${decision.membership.ranch.id}\u0000${record.id}',
          ),
          record: record,
          session: decision.session,
          membership: decision.membership,
          service: decision.service,
          writes: decision.writes,
          now: now ?? DateTime.now,
        ),
      ),
    );
  }
}

class _AcceptBody extends StatefulWidget {
  const _AcceptBody({
    super.key,
    required this.record,
    required this.session,
    required this.membership,
    required this.service,
    required this.writes,
    required this.now,
  });

  final TransferRecord record;
  final ActiveSession session;
  final RanchMembership membership;
  final TransferService service;
  final PendingTransferWrites writes;
  final DateTime Function() now;

  @override
  State<_AcceptBody> createState() => _AcceptBodyState();
}

class _AcceptBodyState extends State<_AcceptBody> {
  late final Map<String, TextEditingController> _folios = {
    for (final id in widget.record.animalIds) id: TextEditingController(),
  };
  final TextEditingController _date = TextEditingController();
  final Set<String> _checked = {};
  Map<String, String> _folioErrors = {};
  String? _dateError;
  String? _alertsError;
  bool _sending = false;
  ({StatusKind kind, String title, String message, String? reference})? _notice;

  /// Aceptación de esta pantalla que terminó en conflicto o rechazo; la
  /// siguiente la corrige y la enlaza (`supersedes_operation_id`).
  String? _supersedes;

  String get _ranchId => widget.membership.ranch.id;
  List<TransferAlert> get _alerts => widget.record.alerts ?? const [];

  @override
  void dispose() {
    for (final controller in _folios.values) {
      controller.dispose();
    }
    _date.dispose();
    super.dispose();
  }

  String _label(int index) {
    final id = widget.record.animalIds[index];
    final folio = widget.record.animalLabels[id];
    return folio == null
        ? 'Animal ${index + 1} de ${widget.record.animalIds.length}'
        : 'Animal con folio de origen $folio';
  }

  Future<void> _accept() async {
    final record = widget.record;
    final today = transferToday(widget.now());
    final folioErrors = destinationFolioProblems({
      for (final entry in _folios.entries) entry.key: entry.value.text,
    });
    final dateError = pastDateProblem(_date.text, today);
    final alertsError = _alerts.every((a) => _checked.contains(a.id))
        ? null
        : 'Marca cada aviso para indicar que lo leíste.';
    setState(() {
      _folioErrors = folioErrors;
      _dateError = dateError;
      _alertsError = alertsError;
      _notice = null;
    });
    if (folioErrors.isNotEmpty || dateError != null || alertsError != null) {
      return;
    }
    final date = CalendarDate.tryParse(_date.text.trim())!;
    final folios = [
      for (final id in record.animalIds)
        TransferFolio(animalId: id, folio: _folios[id]!.text.trim()),
    ];
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Aceptar la transferencia?'),
        content: SingleChildScrollView(
          child: Text(
            [
              'Recibirás ${folios.length == 1 ? '1 animal' : '${folios.length} animales'} '
                  'en ${widget.membership.ranch.name} con fecha de entrega '
                  '${formatTransferDate(date)}.',
              for (var i = 0; i < folios.length; i++)
                '• ${_label(i)} → folio ${folios[i].folio}',
              'La pertenencia cambia una sola vez, para todo el lote.',
            ].join('\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Aceptar'),
          ),
        ],
      ),
    );
    final account = widget.session.account.id;
    if (accepted != true ||
        !mounted ||
        _sending ||
        !widget.writes.canStart(account, _ranchId)) {
      return;
    }
    setState(() => _sending = true);
    final result = await widget.writes.start(
      widget.service,
      accountId: account,
      ranchId: _ranchId,
      write: TransferAcceptance(
        id: record.id,
        baseVersion: record.version,
        folios: folios,
        deliveryDate: date,
        acknowledged: _alerts,
        versions: record.proposedVersions!,
      ),
      supersedes: _supersedes,
    );
    if (!mounted) return;
    final kept = widget.writes.pendingFor(account, _ranchId) != null;
    if (!kept) {
      switch (result) {
        // El folio ocupado se resuelve aquí, antes de aceptar: cambiarlo es
        // una operación nueva (DOC-002 1.6.14.D), enlazada a esta.
        case TransferWriteConflict(
          kind: TransferConflictKind.folio,
          :final folioAnimalIndexes,
        ):
          setState(() {
            _sending = false;
            _notice = transferResultNotice(result);
            _supersedes = widget.writes.unappliedFor(account, _ranchId);
            _folioErrors = {
              for (final index in folioAnimalIndexes)
                if (index >= 0 && index < record.animalIds.length)
                  record.animalIds[index]:
                      'Este folio ya está ocupado en tu rancho.',
            };
          });
          return;
        // Datos no admitidos (ADR-002): se marcan los campos conocidos y la
        // persona corrige sin perder lo escrito.
        case TransferWriteRejected(:final details):
          final folioErrors = <String, String>{};
          String? dateError;
          for (final detail in details) {
            final field = detail.field ?? '';
            final match = RegExp(r'^folios_destino\[(\d+)\]').firstMatch(field);
            final index = match == null ? null : int.parse(match.group(1)!);
            if (index != null &&
                index >= 0 &&
                index < record.animalIds.length) {
              folioErrors[record.animalIds[index]] = detail.message;
            } else if (field == 'fecha_entrega') {
              dateError = detail.message;
            }
          }
          setState(() {
            _sending = false;
            _notice = transferResultNotice(result);
            _supersedes = widget.writes.unappliedFor(account, _ranchId);
            _folioErrors = folioErrors;
            _dateError = dateError;
          });
          return;
        default:
          break;
      }
    }
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final notice = _notice;
    final error = Theme.of(context).colorScheme.error;
    final hasErrors =
        _folioErrors.isNotEmpty || _dateError != null || _alertsError != null;
    return _DecisionForm(
      action: FilledButton(
        onPressed: _sending ||
                !widget.writes.canStart(widget.session.account.id, _ranchId)
            ? null
            : () => unawaited(_accept()),
        child: Text(_sending ? 'Enviando…' : 'Revisar y aceptar el lote'),
      ),
      supporting: hasErrors
          ? Semantics(
              liveRegion: true,
              child: const Text('Revisa los datos marcados.'),
            )
          : null,
      children: [
        if (notice != null) ...[
          StatusPanel(
            kind: notice.kind,
            title: notice.title,
            message: notice.message,
            supportReference: notice.reference,
            liveRegion: true,
          ),
          const SizedBox(height: 16),
        ],
        SectionHeading(
          'Recibe ${widget.membership.ranch.name}',
          large: true,
        ),
        const SizedBox(height: 4),
        Text(
          'Desde ${transferRanchName(widget.session, record.originRanchId)}',
        ),
        const SizedBox(height: 8),
        const Text(wholeLotText),
        const SizedBox(height: 16),
        const SectionHeading('Folio de cada animal en tu rancho'),
        const Text(
          'Escribe un folio que no esté ocupado en tu rancho. Si está '
          'ocupado, no se acepta ningún animal hasta que elijas otro.',
        ),
        for (var i = 0; i < record.animalIds.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TextField(
              controller: _folios[record.animalIds[i]],
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: _label(i),
                helperText: 'Folio en ${widget.membership.ranch.name}',
                errorText: _folioErrors[record.animalIds[i]],
              ),
              onChanged: (_) {
                if (_folioErrors.containsKey(record.animalIds[i])) {
                  setState(
                    () =>
                        _folioErrors = Map.of(_folioErrors)
                          ..remove(record.animalIds[i]),
                  );
                }
              },
            ),
          ),
        const SizedBox(height: 16),
        TextField(
          controller: _date,
          keyboardType: TextInputType.datetime,
          decoration: InputDecoration(
            labelText: 'Fecha de entrega',
            helperText: record.deliveryDate == null
                ? 'AAAA-MM-DD. No puede ser posterior a hoy.'
                : 'AAAA-MM-DD. Propuesta: '
                      '${formatTransferDate(record.deliveryDate!)}. No puede '
                      'ser posterior a hoy.',
            errorText: _dateError,
          ),
          onChanged: (_) {
            if (_dateError != null) setState(() => _dateError = null);
          },
        ),
        if (record.deliveryDate != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => setState(() {
                _date.text = record.deliveryDate!.toWire();
                _dateError = null;
              }),
              child: const Text('Usar la fecha propuesta'),
            ),
          ),
        const SizedBox(height: 16),
        const SectionHeading('Avisos sanitarios y documentación'),
        _AlertChecklist(
          alerts: _alerts,
          checked: _checked,
          onChanged: (alert, value) => setState(() {
            value ? _checked.add(alert.id) : _checked.remove(alert.id);
            _alertsError = null;
          }),
        ),
        if (_alertsError != null)
          Text(_alertsError!, style: TextStyle(color: error)),
        const SizedBox(height: 16),
        const StatusPanel(
          kind: StatusKind.info,
          title: 'Qué historial recibes',
          message: historyLimitsText,
        ),
        const SizedBox(height: 16),
        const StatusPanel(
          kind: StatusKind.info,
          title: 'La transferencia no es un trámite oficial',
          message: sanitaryNoticeText,
        ),
        const SizedBox(height: 24),
        if (hasErrors) ...[
          StatusPanel(
            kind: StatusKind.error,
            title: 'Revisa lo marcado antes de aceptar.',
            message: [
              if (_folioErrors.isNotEmpty)
                _folioErrors.length == 1
                    ? 'Un folio necesita corrección.'
                    : '${_folioErrors.length} folios necesitan corrección.',
              ?_dateError,
              ?_alertsError,
            ].join('\n'),
            liveRegion: true,
          ),
          const SizedBox(height: 16),
        ],
      ],
    );
  }
}

class _DecisionForm extends StatelessWidget {
  const _DecisionForm({
    required this.action,
    required this.children,
    this.supporting,
  });

  final Widget action;
  final List<Widget> children;
  final Widget? supporting;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
          children: children,
        ),
      ),
      FieldActionBar(child: action, supporting: supporting),
    ],
  );
}
