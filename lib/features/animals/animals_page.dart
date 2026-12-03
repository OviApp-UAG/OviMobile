import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../producer/producer_field_tools.dart';

import '../../session/session_controller.dart';
import '../../session/session_models.dart';
import '../../ui/status_views.dart';
import '../diets/diets_page.dart';
import '../health/health_page.dart';
import '../transfers/transfers_page.dart';
import 'animal_catalogs.dart';
import 'animal_display.dart';
import 'animal_fields.dart';
import 'animal_models.dart';
import 'animal_record_page.dart';
import 'animal_service.dart';
import 'pending_animal_registrations.dart';
import 'register_animal_page.dart';

/// Permiso técnico para consultar animales (1.6.1 «Permisos utilizados»).
const String animalsViewPermission = 'animals.view';

/// Permiso técnico para registrar animales.
const String animalsCreatePermission = 'animals.create';

/// Texto del estado vacío.
const String noAnimalsText =
    'Este rancho todavía no tiene animales registrados.';

/// Título del aviso de un alta sin resultado conocido.
String pendingAnimalTitle(String folio) =>
    'El alta del folio $folio no tiene resultado conocido';

/// Título del aviso de un alta que el servidor no procesó (401 o 429) y que
/// nunca estuvo en duda.
String pendingAnimalNotProcessedTitle(String folio) =>
    'El alta del folio $folio no se procesó';

/// Destino «Ovinos»: inventario en línea del rancho activo, búsqueda por
/// folio exacto, ficha y alta de animales comprados, donados o por
/// regularización (MOB-010).
///
/// La interfaz solo oculta o explica según los permisos del vínculo activo
/// (`animals.view` para consultar y `animals.create` para registrar, sea
/// cual sea el perfil; RF-05); la autoridad es el servidor.
class AnimalsPage extends StatelessWidget {
  const AnimalsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
    Widget info(String title, String message) => ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        StatusPanel(kind: StatusKind.info, title: title, message: message),
      ],
    );
    switch (session) {
      case NoSession():
        return info(
          'Todavía no hay una sesión iniciada.',
          'Cuando inicies sesión y elijas un rancho, aquí verás sus animales.',
        );
      case ActiveSession(activeMembership: null):
        return info(
          'No hay un rancho activo.',
          'Abre «Rancho» y elige dónde vas a trabajar.',
        );
      case ActiveSession(:final account, activeMembership: final membership?):
        if (!membership.permissions.contains(animalsViewPermission)) {
          return info(
            'Tu vínculo con este rancho no incluye consultar animales.',
            'Si lo necesitas, pide al dueño de ${membership.ranch.name} que '
                'te conceda ese permiso.',
          );
        }
        final service = AnimalServiceScope.maybeOf(context);
        if (service == null) {
          return info(
            'Esta versión no tiene configurado el servidor de OviApp.',
            'La consulta de animales necesita conexión con el servidor. Pide '
                'a quien te entregó la aplicación que la configure.',
          );
        }
        return _AnimalsView(
          key: ValueKey('${account.id}\u0000${membership.ranch.id}'),
          account: account,
          membership: membership,
          service: service,
          registrations: PendingAnimalRegistrationsScope.maybeOf(context),
        );
    }
  }
}

final class _Notice {
  const _Notice({
    required this.kind,
    required this.title,
    required this.message,
    this.animal,
  });

  final StatusKind kind;
  final String title;
  final String message;

  /// Animal recién registrado que se puede abrir.
  final AnimalRecord? animal;
}

class _AnimalsView extends StatefulWidget {
  const _AnimalsView({
    super.key,
    required this.account,
    required this.membership,
    required this.service,
    required this.registrations,
  });

  final Account account;
  final RanchMembership membership;
  final AnimalService service;
  final PendingAnimalRegistrations? registrations;

  @override
  State<_AnimalsView> createState() => _AnimalsViewState();
}

class _AnimalsViewState extends State<_AnimalsView> {
  final _search = TextEditingController();
  final _scrollController = ScrollController();
  String? _searchError;

  /// Filtro de folio vigente, o `null` para todo el inventario.
  String? _filter;

  /// Cambia con cada consulta nueva: una respuesta de una consulta anterior
  /// se descarta (ADR-003).
  int _generation = 0;

  bool _loading = false;
  bool _loadingMore = false;
  bool _fromDevice = false;
  List<AnimalRecord> _animals = const [];
  AnimalPagination? _pagination;
  AnimalListFailed? _failure;
  AnimalListFailed? _moreFailure;

  AnimalCatalog? _breeds;
  AnimalCatalog? _colors;

  _Notice? _notice;

  /// Hay una ficha o un formulario abierto desde esta vista: un segundo
  /// toque mientras tanto no abre otra página.
  bool _routeOpen = false;

  String get _ranchId => widget.membership.ranch.id;

  bool get _canCreate =>
      widget.membership.permissions.contains(animalsCreatePermission);

  /// El alta se ofrece según la concesión del vínculo activo, no según el
  /// perfil: RF-05 incluye al trabajador con captura y `POST R/animals/`
  /// exige `animals.create`. De dónde sale el propietario lo resuelve el
  /// formulario.
  bool get _canRegister => _canCreate && widget.registrations != null;

  bool get _isOwner => widget.membership.profile == 'OWNER';

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
    unawaited(_loadCatalogs());
  }

  @override
  void dispose() {
    _search.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadCatalogs() async {
    final breeds = await widget.service.loadCatalog(CatalogKind.breed);
    if (!mounted) return;
    if (breeds case AnimalCatalogLoaded(:final catalog)) {
      setState(() => _breeds = catalog);
    }
    final colors = await widget.service.loadCatalog(CatalogKind.color);
    if (!mounted) return;
    if (colors case AnimalCatalogLoaded(:final catalog)) {
      setState(() => _colors = catalog);
    }
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _failure = null;
      _moreFailure = null;
      _animals = const [];
      _pagination = null;
    });
    final result = await widget.service.listAnimals(
      ranchId: _ranchId,
      folio: _filter,
    );
    if (!mounted || generation != _generation) return;
    setState(() {
      _loading = false;
      switch (result) {
        case AnimalListLoaded(
          :final animals,
          :final pagination,
          :final fromDevice,
        ):
          _animals = animals;
          _pagination = pagination;
          _fromDevice = fromDevice;
        case final AnimalListFailed failure:
          _failure = failure;
      }
    });
  }

  Future<void> _loadMore() async {
    final pagination = _pagination;
    if (pagination == null || !pagination.hasNext || _loadingMore) return;
    final generation = _generation;
    setState(() {
      _loadingMore = true;
      _moreFailure = null;
    });
    final result = await widget.service.listAnimals(
      ranchId: _ranchId,
      page: pagination.page + 1,
      pageSize: pagination.pageSize,
      folio: _filter,
    );
    if (!mounted || generation != _generation) return;
    setState(() {
      _loadingMore = false;
      switch (result) {
        case AnimalListLoaded(
          :final animals,
          pagination: final next,
          :final fromDevice,
        ):
          _animals = [..._animals, ...animals];
          _pagination = next;
          _fromDevice = _fromDevice || fromDevice;
        case final AnimalListFailed failure:
          _moreFailure = failure;
      }
    });
  }

  void _applySearch() {
    final text = _search.text;
    if (text.trim().isEmpty) {
      setState(() => _searchError = 'Escribe un folio para buscar.');
      return;
    }
    if (!isValidFolio(text)) {
      setState(() => _searchError = folioFormatMessage);
      return;
    }
    setState(() {
      _searchError = null;
      _filter = trimFolio(text);
    });
    unawaited(_reload());
  }

  void _clearSearch() {
    _search.clear();
    setState(() {
      _searchError = null;
      _filter = null;
    });
    unawaited(_reload());
  }

  Future<void> _openRecord(AnimalRecord animal) async {
    if (_routeOpen) return;
    _routeOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AnimalRecordPage(
            initialFromDevice: _fromDevice,
            service: widget.service,
            ranchId: _ranchId,
            animalId: animal.id,
            initial: animal,
            breeds: _breeds,
            colors: _colors,
          ),
        ),
      );
    } finally {
      _routeOpen = false;
    }
  }

  Future<void> _openRegister({String? operationId}) async {
    final registrations = widget.registrations;
    // Un doble toque no abre dos formularios.
    if (registrations == null || _routeOpen) return;
    _routeOpen = true;
    final AnimalRegistrationResult? result;
    try {
      result = await _pushRegister(registrations, operationId);
    } finally {
      _routeOpen = false;
    }
    if (!mounted) return;
    if (registrations.pendingFor(widget.account.id, _ranchId).isNotEmpty &&
        _scrollController.hasClients) {
      // El aviso de un alta conservada aparece al principio de la lista. Al
      // volver del formulario, deja visible ese estado para que no quede
      // oculto por el desplazamiento que se usó para alcanzar el botón.
      _scrollController.jumpTo(_scrollController.position.minScrollExtent);
    }
    if (result == null) return;
    setState(() {
      _notice = switch (result) {
        AnimalRegistered(:final animal) => _registeredNotice(animal),
        AnimalRegistrationConfirmed(:final folio, :final recordWithheld) =>
          _Notice(
            kind: StatusKind.success,
            title: 'El servidor confirmó el alta del folio $folio.',
            message: recordWithheld
                ? 'El servidor no indicó cuál es su ficha. Búscalo en esta '
                      'lista y no lo captures de nuevo; si no aparece, '
                      'avisa a soporte.'
                : 'No se pudo cargar su ficha en este momento. Búscalo en '
                      'esta lista; no lo captures de nuevo.',
          ),
        AnimalRegistrationUnderReview(:final folio) => _Notice(
          kind: StatusKind.info,
          title: 'El alta del folio $folio quedó en revisión.',
          message:
              'Todavía no forma parte del inventario. Se aplicará solo si la '
              'revisión la aprueba.',
        ),
        AnimalRegistrationConflict(:final message) => _Notice(
          kind: StatusKind.warning,
          title: message.title,
          message:
              'Busca el folio en esta lista para revisar si el animal ya '
              'aparece antes de capturarlo otra vez.',
        ),
        _ => null,
      };
    });
    unawaited(_reload());
  }

  Future<AnimalRegistrationResult?> _pushRegister(
    PendingAnimalRegistrations registrations,
    String? operationId,
  ) {
    return Navigator.of(context).push<AnimalRegistrationResult>(
      MaterialPageRoute<AnimalRegistrationResult>(
        builder: (_) => RegisterAnimalPage(
          service: widget.service,
          registrations: registrations,
          accountId: widget.account.id,
          accountName: widget.account.name,
          ranchId: _ranchId,
          ranchName: widget.membership.ranch.name,
          accountIsOwner: _isOwner,
          operationId: operationId,
        ),
      ),
    );
  }

  /// El alta se conserva solo porque el servidor no la procesó (401 o 429)
  /// y nunca estuvo en duda.
  static bool _notProcessed(PendingAnimalRegistration item) =>
      !item.inDoubt && item.lastFailure != null;

  String _pendingTitle(PendingAnimalRegistration item) => _notProcessed(item)
      ? pendingAnimalNotProcessedTitle(item.draft.trimmedFolio)
      : pendingAnimalTitle(item.draft.trimmedFolio);

  String _pendingMessage(PendingAnimalRegistration item) {
    final failure = item.lastFailure;
    if (failure != null && _notProcessed(item)) {
      return '${failure.message.title} ${failure.message.action} El servidor '
          'no procesó el envío, así que el animal no se registró con él. '
          'Cuando puedas, reintenta el mismo envío: no tienes que capturarlo '
          'otra vez.';
    }
    return [
      if (failure != null)
        ...switch (failure.kind) {
          AnimalRegistrationFailureKind.outcomeUnknown => const <String>[],
          AnimalRegistrationFailureKind.resultUnavailable => [
            'No se pudo consultar si el animal ya se registró.',
            failure.message.title,
          ],
          AnimalRegistrationFailureKind.notProcessed ||
          AnimalRegistrationFailureKind.knownRejection => [
            failure.message.title,
            'Esa respuesta no dice qué pasó con el envío anterior.',
          ],
        },
      'No sabemos si este animal se registró. Toca «Reintentar» para '
          'consultarlo con el servidor: no tienes que capturarlo otra vez '
          'y, si ya se había registrado, no se registrará otro.',
    ].join(' ');
  }

  _Notice _registeredNotice(AnimalRecord animal) {
    final quality = qualityAppearance(animal.qualityCode).label;
    final pending = animal.pendingMissing;
    return _Notice(
      kind: StatusKind.success,
      title: 'Animal registrado con folio ${animal.folio}.',
      message: [
        'Calidad del registro según el servidor: $quality.',
        if (pending.isNotEmpty)
          'Queda pendiente: '
              '${pending.map((item) => missingFieldLabel(item.field).toLowerCase()).join(', ')}.',
        if (animal.evidencePending)
          'Falta la fotografía. $animalPhotoLaterText',
      ].join(' '),
      animal: animal,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final registrations = widget.registrations;
    final pending =
        registrations?.pendingFor(widget.account.id, _ranchId) ??
        const <PendingAnimalRegistration>[];
    final notice = _notice;
    final pagination = _pagination;

    Widget padded(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: child,
    );

    return ListView(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(0, 20, 0, 24),
      children: [
        padded(const SectionHeading('Ovinos', large: true)),
        const SizedBox(height: 12),
        padded(
          TextField(
            controller: _search,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _applySearch(),
            onChanged: (_) {
              if (_searchError != null) setState(() => _searchError = null);
            },
            decoration: InputDecoration(
              labelText: 'Folio del ovino',
              prefixIcon: const Icon(Icons.search),
              errorText: _searchError,
              errorMaxLines: 3,
            ),
          ),
        ),
        const SizedBox(height: 8),
        padded(
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: _applySearch,
                child: const Text('Buscar por folio'),
              ),
              if (_filter != null)
                TextButton(
                  onPressed: _clearSearch,
                  child: const Text('Mostrar todos'),
                ),
              if (_canRegister)
                OutlinedButton.icon(
                  onPressed: () => _openRegister(),
                  icon: const Icon(Icons.add),
                  label: const Text(registerAnimalLabel),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        for (final item in pending) ...[
          padded(
            StatusPanel(
              kind: StatusKind.warning,
              title: _pendingTitle(item),
              message: _pendingMessage(item),
              supportReference: item.lastFailure?.supportReference,
              actionLabel: 'Reintentar',
              actionIcon: Icons.refresh,
              onAction: () => _openRegister(operationId: item.operationId),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (notice != null) ...[
          padded(
            StatusPanel(
              kind: notice.kind,
              title: notice.title,
              message: notice.message,
              liveRegion: true,
              actionLabel: notice.animal == null ? null : 'Ver ficha',
              actionIcon: Icons.description_outlined,
              onAction: notice.animal == null
                  ? null
                  : () => _openRecord(notice.animal!),
            ),
          ),
          padded(
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () => setState(() => _notice = null),
                child: const Text('Entendido'),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (_fromDevice) ...[
          padded(
            const StatusPanel(
              kind: StatusKind.info,
              title: 'Copia en este teléfono',
              message: 'Se muestran los últimos datos consultados.',
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_loading)
          padded(const LoadingView(label: 'Consultando los animales…'))
        else if (_failure case final failure?)
          padded(
            StatusPanel(
              kind: StatusKind.error,
              title: failure.message.title,
              message: failure.message.action,
              supportReference: failure.supportReference,
              actionLabel: 'Reintentar',
              onAction: _reload,
              liveRegion: true,
            ),
          )
        else if (pagination != null && _animals.isEmpty)
          padded(
            StatusPanel(
              kind: StatusKind.empty,
              title: _filter == null
                  ? noAnimalsText
                  : 'No hay un animal con el folio $_filter en este rancho.',
              message: _filter == null
                  ? (_canRegister
                        ? 'Usa «$registerAnimalLabel» para dar de alta el '
                              'primero.'
                        : 'Cuando se registren, aparecerán aquí ordenados '
                              'por folio.')
                  : 'Revisa el folio o toca «Mostrar todos».',
              liveRegion: true,
            ),
          )
        else if (pagination != null) ...[
          padded(
            Semantics(
              liveRegion: true,
              child: Text(
                _filter == null
                    ? '${_animals.length} de ${pagination.totalItems} ovinos'
                    : 'Resultado de la búsqueda del folio $_filter.',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Divider(height: 1),
          for (final animal in _animals) ...[
            _AnimalTile(
              animal: animal,
              breedLabel: _breeds?.labelFor(animal.breedCode),
              onTap: () => _openRecord(animal),
            ),
            const Divider(height: 1, indent: 20, endIndent: 20),
          ],
          if (_moreFailure case final failure?)
            padded(
              StatusPanel(
                kind: StatusKind.error,
                title: failure.message.title,
                message: failure.pageNotFound
                    ? 'La lista cambió mientras la consultabas. Vuelve a '
                          'cargarla desde el principio.'
                    : failure.message.action,
                supportReference: failure.supportReference,
                actionLabel: failure.pageNotFound
                    ? 'Volver al principio'
                    : 'Reintentar',
                onAction: failure.pageNotFound ? _reload : _loadMore,
                liveRegion: true,
              ),
            ),
          if (pagination.hasNext && _moreFailure == null) ...[
            const SizedBox(height: 8),
            padded(
              _loadingMore
                  ? const LoadingView(label: 'Cargando más animales…')
                  : OutlinedButton(
                      onPressed: _loadMore,
                      child: const Text('Cargar más'),
                    ),
            ),
          ],
        ],
        const SizedBox(height: 24),
        padded(
          const ExpansionTile(
            title: Text('Otras tareas del rancho'),
            tilePadding: EdgeInsets.zero,
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HealthEntryButton(),
              ProducerRanchTools(),
              DietsEntryButton(),
              TransfersEntryButton(),
            ],
          ),
        ),
      ],
    );
  }
}

class _AnimalTile extends StatelessWidget {
  const _AnimalTile({
    required this.animal,
    required this.breedLabel,
    required this.onTap,
  });

  final AnimalRecord animal;
  final String? breedLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sexIcon = switch (animal.sex) {
      AnimalSex.female => Icons.female,
      AnimalSex.male => Icons.male,
      AnimalSex.undetermined => Icons.remove,
    };
    return Material(
      color: theme.colorScheme.surface,
      child: ListTile(
        minTileHeight: 64,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        leading: ExcludeSemantics(
          child: SizedBox.square(
            dimension: 40,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                border: Border.all(color: theme.colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(sexIcon, color: theme.colorScheme.onSurface),
            ),
          ),
        ),
        onTap: onTap,
        title: Text(
          'Folio ${animal.folio}',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text([
              animal.sex.label,
              if (animal.stage case final stage?) stage.label,
              if (breedLabel case final breed?) breed,
            ].join(' · ')),
            if (animal.inventory != InventoryState.active &&
                animal.inventory != null)
              Text(animal.inventory!.label),
            if (animal.quality != RecordQuality.complete)
              Text(animal.quality?.label ?? 'Estado del registro no disponible'),
          ],
        ),
        trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
      ),
    );
  }
}
