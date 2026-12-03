import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../genealogy/api_genealogy.dart';
import '../../genealogy/genealogy_page.dart';
import '../../session/session_controller.dart';
import '../../ui/status_views.dart';
import '../../weights/weight_entry.dart';
import '../births/birth_history.dart';
import '../births/protected_birth_entry.dart';
import '../health/health_page.dart';
import '../producer/producer_field_tools.dart';
import 'animal_catalogs.dart';
import 'animal_display.dart';
import 'animal_fields.dart';
import 'animal_models.dart';
import 'animal_service.dart';

/// Ficha del animal (RF-05, RF-15): folio al frente, identidad de campo,
/// edad con su precisión, calidad del registro con sus faltantes y padres
/// cuando el servidor los incluye. Nunca muestra identificadores internos.
///
/// Consulta en línea `GET A/`. Si recibe [initial] lo muestra de inmediato y
/// permite actualizarlo.
class AnimalRecordPage extends StatefulWidget {
  const AnimalRecordPage({
    super.key,
    required this.service,
    required this.ranchId,
    required this.animalId,
    this.initial,
    this.initialFromDevice = false,
    this.breeds,
    this.colors,
    this.today,
  });

  final AnimalService service;
  final String ranchId;
  final String animalId;
  final AnimalRecord? initial;
  final bool initialFromDevice;
  final AnimalCatalog? breeds;
  final AnimalCatalog? colors;

  /// Fecha de hoy para calcular edades; por omisión, la del dispositivo.
  final DateTime Function()? today;

  @override
  State<AnimalRecordPage> createState() => _AnimalRecordPageState();
}

class _AnimalRecordPageState extends State<AnimalRecordPage> {
  AnimalRecord? _animal;
  AnimalDetailFailed? _failure;
  bool _loading = false;
  late bool _fromDevice = widget.initialFromDevice;
  AnimalCatalog? _breeds;
  AnimalCatalog? _colors;

  @override
  void initState() {
    super.initState();
    _animal = widget.initial;
    _breeds = widget.breeds;
    _colors = widget.colors;
    if (_animal == null) unawaited(_load());
    unawaited(_loadMissingCatalogs());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failure = null;
    });
    final result = await widget.service.fetchAnimal(
      ranchId: widget.ranchId,
      animalId: widget.animalId,
    );
    if (!mounted) return;
    setState(() {
      _loading = false;
      switch (result) {
        case AnimalDetailLoaded(:final animal, :final fromDevice):
          _animal = animal;
          _fromDevice = fromDevice;
        case final AnimalDetailFailed failure:
          _failure = failure;
          if (failure.accessLost) {
            _animal = null;
            _fromDevice = false;
          }
      }
    });
  }

  Future<void> _loadMissingCatalogs() async {
    if (_breeds == null) {
      final result = await widget.service.loadCatalog(CatalogKind.breed);
      if (mounted && result is AnimalCatalogLoaded) {
        setState(() => _breeds = result.catalog);
      }
    }
    if (_colors == null) {
      final result = await widget.service.loadCatalog(CatalogKind.color);
      if (mounted && result is AnimalCatalogLoaded) {
        setState(() => _colors = result.catalog);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final animal = _animal;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          animal == null ? 'Ficha del animal' : 'Folio ${animal.folio}',
        ),
        actions: [
          IconButton(
            tooltip: 'Actualizar la ficha',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            if (_loading) ...[
              const LoadingView(label: 'Consultando la ficha…'),
              const SizedBox(height: 16),
            ],
            if (_fromDevice)
              const StatusPanel(
                kind: StatusKind.info,
                title: 'Copia en este teléfono',
                message: 'Se muestran los últimos datos consultados.',
              ),
            if (_failure case final failure?) ...[
              StatusPanel(
                kind: StatusKind.error,
                title: failure.message.title,
                message: animal == null
                    ? failure.message.action
                    : '${failure.message.action} Se muestran los datos que '
                          'ya tenías en pantalla.',
                supportReference: failure.supportReference,
                actionLabel: 'Reintentar',
                onAction: _load,
                liveRegion: true,
              ),
              const SizedBox(height: 16),
            ],
            if (animal != null) ..._content(context, animal),
          ],
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context, AnimalRecord animal) {
    final theme = Theme.of(context);
    final today = CalendarDate.fromDateTime((widget.today ?? DateTime.now)());
    final pending = animal.pendingMissing;
    final quality = animal.quality;
    // Sin fecha exacta la etapa es estimada. Si el perfil no puede consultar
    // la fecha, no se afirma ni una cosa ni la otra.
    final estimatedStage = animal.includesBirthDate && animal.birthDate == null;

    Widget line(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(text, style: theme.textTheme.bodyLarge),
    );

    return [
      const SectionHeading('Identidad'),
      const SizedBox(height: 8),
      line('Sexo: ${animal.sex.label}'),
      line('Raza: ${describeCatalogCode(_breeds, animal.breedCode)}'),
      line('Color: ${describeCatalogCode(_colors, animal.colorCode)}'),
      if (animal.entryDate case final entryDate?)
        line('Ingreso: ${formatCalendarDate(entryDate)}'),
      const SizedBox(height: 16),
      const SectionHeading('Estado'),
      const SizedBox(height: 8),
      RecordQualityLabel(code: animal.qualityCode),
      line(
        'Inventario: '
        '${describeStatusCode(animal.inventory?.label, animal.inventoryCode)}',
      ),
      line(switch (animal.stageCode) {
        null when !animal.includesStage => stageWithheldText,
        null => 'Etapa: sin calcular.',
        final code =>
          'Etapa${estimatedStage ? ' (estimada)' : ''}: '
              '${describeStatusCode(animal.stage?.label, code)}',
      }),
      if (animal.sex != AnimalSex.male)
        line(
          'Gestación: '
          '${animal.conditionCode == 'NOT_AVAILABLE' ? 'No disponible' : describeStatusCode(animal.condition?.label, animal.conditionCode)}',
        ),
      const SizedBox(height: 16),
      HealthEntryButton(animal: animal),
      WeightEntry(animal: animal),
      ProtectedBirthEntry.forAnimal(animal: animal),
      _birthHistoryEntry(context, animal),
      ProducerAnimalTools(animal: animal),
      const SizedBox(height: 16),
      if (animal.evidencePending) ...[
        const StatusPanel(
          kind: StatusKind.warning,
          title: 'Pendiente de evidencia',
          message: 'A esta ficha le falta la fotografía. $animalPhotoLaterText',
        ),
        const SizedBox(height: 16),
      ],
      if (quality == RecordQuality.underReview) ...[
        const StatusPanel(
          kind: StatusKind.info,
          title: 'Registro en revisión',
          message:
              'Esta ficha está en revisión. Su resultado lo decide quien '
              'revisa; no se cambia desde aquí.',
        ),
        const SizedBox(height: 16),
      ],
      const SectionHeading('Edad'),
      const SizedBox(height: 8),
      for (final text in describeAge(animal, today)) line(text),
      const SizedBox(height: 16),
      if (animal.evidenceIds.isEmpty) line('Fotografías: ninguna registrada.'),
      const SizedBox(height: 16),
      const SectionHeading('Datos pendientes'),
      const SizedBox(height: 8),
      if (pending.isEmpty)
        line('No hay datos declarados como faltantes.')
      else
        for (final item in pending)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    missingFieldLabel(item.field),
                    style: theme.textTheme.titleSmall,
                  ),
                  if (item.reason case final reason?) Text('Motivo: $reason'),
                  if (item.recordedAt case final recorded?)
                    Text('Registrado el ${formatInstantDate(recorded)}.'),
                ],
              ),
            ),
          ),
      if (animal.includesMother || animal.includesFather) ...[
        const SizedBox(height: 16),
        const SectionHeading('Padres'),
        const SizedBox(height: 8),
        if (animal.includesMother)
          line(
            'Madre: ${animal.mother == null ? 'sin capturar.' : describeParent(animal.mother!, female: true)}',
          ),
        if (animal.includesFather)
          line(
            'Padre: ${animal.father == null ? 'sin capturar.' : describeParent(animal.father!, female: false)}',
          ),
      ],
      _genealogyEntry(context, animal),
    ];
  }

  Widget _genealogyEntry(BuildContext context, AnimalRecord animal) {
    final api = ProducerFieldToolsScope.clientOf(context);
    if (api == null) return const SizedBox.shrink();
    final session = SessionScope.of(context);
    final active = session.state;
    if (active is! ActiveSession ||
        active.activeRanch?.id != widget.ranchId ||
        !active.effectivePermissions.contains('animal.read')) {
      return const SizedBox.shrink();
    }
    bool isCurrent() => context.mounted && identical(session.state, active);
    return OutlinedButton.icon(
      icon: const Icon(Icons.account_tree_outlined),
      label: const Text('Consultar genealogía'),
      onPressed: () {
        if (!isCurrent()) return;
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (routeContext) => GenealogyPage(
                folio: animal.folio,
                load: () => loadGenealogy(
                  api: api,
                  ranchId: widget.ranchId,
                  animalId: animal.id,
                  isCurrent: isCurrent,
                ),
                onOpenAnimal: (id) {
                  if (!isCurrent() || !routeContext.mounted) return;
                  _openRelative(routeContext, id);
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _birthHistoryEntry(BuildContext context, AnimalRecord animal) {
    final api = ProducerFieldToolsScope.clientOf(context);
    if (api == null || animal.sex != AnimalSex.female) {
      return const SizedBox.shrink();
    }
    final session = SessionScope.of(context);
    final active = session.state;
    if (active is! ActiveSession ||
        active.activeRanch?.id != widget.ranchId ||
        !active.effectivePermissions.contains('birth.read')) {
      return const SizedBox.shrink();
    }
    bool current() => context.mounted && identical(session.state, active);
    return OutlinedButton.icon(
      icon: const Icon(Icons.history),
      label: const Text('Historial de partos'),
      onPressed: () {
        if (!current()) return;
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => BirthHistoryPage(
                api: api,
                ranchId: widget.ranchId,
                motherId: animal.id,
                motherFolio: animal.folio,
                isCurrent: current,
                openChild: _openRelative,
              ),
            ),
          ),
        );
      },
    );
  }

  void _openRelative(BuildContext context, String id) {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AnimalRecordPage(
            service: widget.service,
            ranchId: widget.ranchId,
            animalId: id,
            breeds: _breeds,
            colors: _colors,
          ),
        ),
      ),
    );
  }
}
