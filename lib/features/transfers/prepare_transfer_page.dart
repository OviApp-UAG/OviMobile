/// Preparar un borrador de transferencia desde el rancho activo (MOB-037,
/// REGLAS 7.4: «Un trabajador con permiso puede preparar un borrador; un
/// dueño del origen confirma»).
///
/// Nada viene marcado: la persona elige cada animal, el rancho destino, la
/// fecha y el motivo. Al pasar a la revisión la lista se congela con la
/// versión de cada animal que se vio, y eso es exactamente lo que se envía.
/// El borrador no cambia propiedad ni inventario.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../session/session_models.dart';
import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';
import '../animals/animal_fields.dart' show CalendarDate;
import '../animals/animal_models.dart';
import '../animals/animal_service.dart';
import 'pending_transfer_writes.dart';
import 'transfer_grants.dart';
import 'transfer_models.dart';
import 'transfer_service.dart';
import 'transfer_texts.dart';
import 'transfers_page.dart' show transferRanchName, transferResultNotice;

class PrepareTransferPage extends StatelessWidget {
  const PrepareTransferPage({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
    final scope = TransferScope.maybeOf(context);
    final animals = AnimalServiceScope.maybeOf(context);
    final membership = session is ActiveSession
        ? session.activeMembership
        : null;
    final Widget body;
    if (session is! ActiveSession ||
        membership == null ||
        scope == null ||
        scope.service == null ||
        animals == null ||
        !canPrepareTransfer(membership)) {
      body = ListView(
        padding: const EdgeInsets.all(20),
        children: const [
          StatusPanel(
            kind: StatusKind.info,
            title: 'No puedes preparar transferencias aquí.',
            message:
                'Se necesita un rancho activo con el permiso de preparar '
                'movimientos y conexión con el servidor de OviApp.',
          ),
        ],
      );
    } else {
      body = _PrepareBody(
        key: ValueKey('${session.account.id}\u0000${membership.ranch.id}'),
        session: session,
        membership: membership,
        service: scope.service!,
        writes: scope.writes,
        animals: animals,
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text(prepareTransferLabel)),
      body: SafeArea(child: body),
    );
  }
}

class _PrepareBody extends StatefulWidget {
  const _PrepareBody({
    super.key,
    required this.session,
    required this.membership,
    required this.service,
    required this.writes,
    required this.animals,
  });

  final ActiveSession session;
  final RanchMembership membership;
  final TransferService service;
  final PendingTransferWrites writes;
  final AnimalService animals;

  @override
  State<_PrepareBody> createState() => _PrepareBodyState();
}

class _PrepareBodyState extends State<_PrepareBody> {
  final List<AnimalRecord> _animals = [];
  int _page = 0;
  bool _hasNext = false;
  bool _loading = false;
  AnimalListFailed? _loadFailure;

  /// Animales elegidos, en el orden en que se marcaron.
  final List<AnimalRecord> _selected = [];
  String? _destinationId;
  final TextEditingController _date = TextEditingController();
  final TextEditingController _reason = TextEditingController();

  String? _animalsError;
  String? _destinationError;
  String? _dateError;
  String? _reasonError;

  /// Borrador congelado para la revisión; `null` mientras se edita.
  TransferDraft? _frozen;
  List<AnimalRecord> _frozenAnimals = const [];
  bool _sending = false;
  bool _checking = false;

  /// Operación de esta pantalla que terminó en conflicto o rechazo.
  String? _supersedes;
  ({StatusKind kind, String title, String message, String? reference})? _notice;

  String get _ranchId => widget.membership.ranch.id;

  List<String> get _problems => [
    ?_animalsError,
    ?_destinationError,
    ?_dateError,
    ?_reasonError,
  ];

  List<RanchMembership> get _destinations => [
    for (final membership in widget.session.memberships)
      if (membership.isActive && membership.ranch.id != _ranchId) membership,
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_loadMore());
  }

  @override
  void dispose() {
    _date.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _loadMore() async {
    if (_loading) return;
    setState(() => _loading = true);
    final result = await widget.animals.listAnimals(
      ranchId: _ranchId,
      page: _page + 1,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      switch (result) {
        case AnimalListLoaded(:final animals, :final pagination):
          _animals.addAll(animals);
          _page++;
          _hasNext = pagination.hasNext;
          _loadFailure = null;
        case AnimalListFailed():
          _loadFailure = result;
      }
    });
  }

  /// Solo un animal activo puede incluirse: uno con transferencia
  /// pendiente ya tiene su movimiento reservado (7.4) y uno muerto,
  /// sacrificado, extraviado o salido no está en el inventario vivo.
  static bool _selectable(AnimalRecord animal) =>
      InventoryState.fromCode(animal.inventoryCode) == InventoryState.active;

  void _toggle(AnimalRecord animal, bool selected) {
    setState(() {
      _selected.removeWhere((a) => a.id == animal.id);
      if (selected) _selected.add(animal);
      _animalsError = null;
    });
  }

  /// Vuelve a leer cada animal elegido para congelar su estado y versión
  /// vigentes (ADR-005: «consulta la versión vigente, revisa y confirma una
  /// operación nueva con versión actual»). Devuelve el problema, o `null`.
  Future<String?> _refreshSelected() async {
    final fresh = <AnimalRecord>[];
    for (final chosen in List.of(_selected)) {
      final result = await widget.animals.fetchAnimal(
        ranchId: _ranchId,
        animalId: chosen.id,
      );
      if (result is! AnimalDetailLoaded || result.animal.id != chosen.id) {
        return 'No se pudo consultar el estado actual de los animales '
            'elegidos. Intenta de nuevo.';
      }
      if (!_selectable(result.animal)) {
        return 'El animal con folio ${result.animal.folio} ya no se puede '
            'incluir: '
            '${InventoryState.fromCode(result.animal.inventoryCode)?.label ?? 'estado no reconocido'}.';
      }
      fresh.add(result.animal);
    }
    _selected
      ..clear()
      ..addAll(fresh);
    return null;
  }

  Future<void> _review() async {
    if (_checking) return;
    final date = CalendarDate.tryParse(_date.text.trim());
    setState(() {
      _animalsError = _selected.isEmpty
          ? 'Marca al menos un animal para transferir.'
          : null;
      _destinationError = _destinationId == null
          ? 'Elige el rancho destino.'
          : null;
      _dateError = date == null
          ? 'Escribe una fecha existente con el formato AAAA-MM-DD.'
          : null;
      _reasonError = transferReasonProblem(_reason.text);
    });
    if (_animalsError != null ||
        _destinationError != null ||
        _dateError != null ||
        _reasonError != null) {
      return;
    }
    setState(() => _checking = true);
    final problem = await _refreshSelected();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _animalsError = problem;
      if (problem == null) {
        _frozenAnimals = List.unmodifiable(_selected);
        _frozen = TransferDraft(
          destinationRanchId: _destinationId!,
          deliveryDate: date!,
          reason: _reason.text,
          versions: [
            for (final animal in _frozenAnimals)
              TransferAnimalVersion(
                animalId: animal.id,
                version: animal.version,
              ),
          ],
        );
        _notice = null;
      }
    });
  }

  Future<void> _send() async {
    final draft = _frozen;
    final account = widget.session.account.id;
    if (draft == null ||
        _sending ||
        !widget.writes.canStart(account, _ranchId)) {
      return;
    }
    setState(() => _sending = true);
    final result = await widget.writes.start(
      widget.service,
      accountId: account,
      ranchId: _ranchId,
      write: draft,
      supersedes: _supersedes,
    );
    if (!mounted) return;
    final kept = widget.writes.pendingFor(account, _ranchId) != null;
    if (result is TransferWriteDone || kept) {
      Navigator.of(context).pop(result);
      return;
    }
    setState(() {
      _sending = false;
      _notice = transferResultNotice(result);
      // El siguiente envío desde esta pantalla corrige este y lo enlaza.
      _supersedes = widget.writes.unappliedFor(account, _ranchId);
    });
  }

  @override
  Widget build(BuildContext context) {
    final frozen = _frozen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: frozen == null ? _form(context) : _summary(frozen),
        ),
        if (frozen == null)
          FieldActionBar(
            child: FilledButton(
              onPressed: _checking ? null : () => unawaited(_review()),
              child: Text(
                _checking ? 'Consultando los animales…' : 'Revisar el borrador',
              ),
            ),
            supporting: _problems.isEmpty
                ? null
                : Semantics(
                    liveRegion: true,
                    child: const Text('Completa los datos marcados.'),
                  ),
          )
        else
          FieldActionBar(
            child: FilledButton(
              onPressed: _sending ||
                      !widget.writes.canStart(
                        widget.session.account.id,
                        _ranchId,
                      )
                  ? null
                  : () => unawaited(_send()),
              child: Text(_sending ? 'Enviando…' : 'Crear el borrador'),
            ),
            supporting: TextButton(
              onPressed: _sending
                  ? null
                  : () => setState(() {
                      _frozen = null;
                      _notice = null;
                    }),
              child: const Text('Volver a editar'),
            ),
          ),
      ],
    );
  }

  Widget _form(BuildContext context) {
    final destinations = _destinations;
    final failure = _loadFailure;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        SectionHeading('Desde ${widget.membership.ranch.name}', large: true),
        const SizedBox(height: 6),
        const Text('El dueño que envía confirma. El dueño que recibe acepta.'),
        const SizedBox(height: 16),
        SectionHeading(
          _selected.isEmpty
              ? 'Elige los ovinos'
              : 'Ovinos elegidos (${_selected.length})',
        ),
        if (_animalsError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _animalsError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        for (final animal in _animals)
          CheckboxListTile(
            value: _selected.any((a) => a.id == animal.id),
            onChanged: _selectable(animal)
                ? (value) => _toggle(animal, value ?? false)
                : null,
            title: Text('Folio ${animal.folio}'),
            subtitle: _selectable(animal)
                ? null
                : Text(
                    'No se puede incluir: '
                    '${InventoryState.fromCode(animal.inventoryCode)?.label ?? 'estado no reconocido'}.',
                  ),
            controlAffinity: ListTileControlAffinity.leading,
          ),
        if (_loading)
          const LoadingView(label: 'Consultando los animales…')
        else if (failure != null)
          StatusPanel(
            kind: StatusKind.error,
            title: failure.message.title,
            message: failure.message.action,
            supportReference: failure.supportReference,
            actionLabel: 'Intentar de nuevo',
            actionIcon: Icons.refresh,
            onAction: () => unawaited(_loadMore()),
          )
        else if (_animals.isEmpty)
          const Text('Este rancho no tiene animales para mostrar.')
        else if (_hasNext)
          TextButton(
            onPressed: () => unawaited(_loadMore()),
            child: const Text('Ver más animales'),
          ),
        const SizedBox(height: 16),
        const SectionHeading('Destino y entrega'),
        if (destinations.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Tu cuenta no está vinculada a otro rancho. Por ahora solo se '
              'puede elegir un destino entre los ranchos de tu cuenta.',
            ),
          ),
        RadioGroup<String>(
          groupValue: _destinationId,
          onChanged: (value) => setState(() {
            _destinationId = value;
            _destinationError = null;
          }),
          child: Column(
            children: [
              for (final membership in destinations)
                RadioListTile<String>(
                  value: membership.ranch.id,
                  title: Text(membership.ranch.name),
                ),
            ],
          ),
        ),
        if (_destinationError != null)
          Text(
            _destinationError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 16),
        TextField(
          controller: _date,
          keyboardType: TextInputType.datetime,
          decoration: InputDecoration(
            labelText: 'Fecha de entrega propuesta',
            helperText: 'AAAA-MM-DD. El destino la confirma al aceptar.',
            errorText: _dateError,
          ),
          onChanged: (_) {
            if (_dateError != null) setState(() => _dateError = null);
          },
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _reason,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(
            labelText: 'Motivo',
            helperText: 'De 10 a 1,000 caracteres.',
            errorText: _reasonError,
          ),
          onChanged: (_) {
            if (_reasonError != null) setState(() => _reasonError = null);
          },
        ),
        const SizedBox(height: 24),
        // Conserva los detalles junto con los campos del borrador.
        if (_problems.isNotEmpty) ...[
          StatusPanel(
            kind: StatusKind.error,
            title: 'Falta información para revisar el borrador.',
            message: _problems.join('\n'),
            liveRegion: true,
          ),
          const SizedBox(height: 16),
        ],
      ],
    );
  }

  Widget _summary(TransferDraft draft) {
    final notice = _notice;
    final destination = transferRanchName(
      widget.session,
      draft.destinationRanchId,
    );
    return ListView(
      // Otra lista: la revisión empieza desde arriba.
      key: const ValueKey('resumen-borrador'),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        const SectionHeading('Revisa el borrador', large: true),
        const SizedBox(height: 16),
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
        Text('Desde: ${widget.membership.ranch.name}'),
        Text('Hacia: $destination'),
        Text('Entrega propuesta: ${formatTransferDate(draft.deliveryDate)}'),
        const SizedBox(height: 8),
        Text('Motivo: ${draft.reason}'),
        const SizedBox(height: 16),
        SectionHeading(
          _frozenAnimals.length == 1
              ? '1 animal'
              : '${_frozenAnimals.length} animales',
        ),
        for (final animal in _frozenAnimals)
          ListTile(
            leading: const Icon(Icons.pets),
            title: Text('Folio ${animal.folio}'),
          ),
        const SizedBox(height: 8),
        const StatusPanel(
          kind: StatusKind.info,
          title: 'El borrador no cambia propiedad ni inventario.',
          message: pendingKeepsInventoryText,
        ),
      ],
    );
  }
}
