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
      appBar: AppBar(title: const Text('Ficha del ovino')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            if (_loading) ...[
              const LoadingView(label: 'Consultando la ficha…'),
              const SizedBox(height: 16),
            ],
            if (_fromDevice) ...[
              const StatusPanel(
                kind: StatusKind.info,
                title: 'Copia en este teléfono',
                message: 'Se muestran los últimos datos consultados.',
              ),
              const SizedBox(height: 12),
            ],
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
    final colors = theme.colorScheme;
    final today = CalendarDate.fromDateTime((widget.today ?? DateTime.now)());
    final pending = animal.pendingMissing;
    final quality = animal.quality;
    // Sin fecha exacta la etapa es estimada. Si el perfil no puede consultar
    // la fecha, no se afirma ni una cosa ni la otra.
    final estimatedStage = animal.includesBirthDate && animal.birthDate == null;

    Widget line(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text, style: theme.textTheme.bodyLarge),
    );

    Widget details(String title, List<Widget> children) => ExpansionTile(
      tilePadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      childrenPadding: const EdgeInsets.only(bottom: 12),
      title: Text(title, style: theme.textTheme.titleMedium),
      children: children,
    );

    return [
      DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(left: BorderSide(color: colors.primary, width: 4)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeading('Folio ${animal.folio}', large: true),
              const SizedBox(height: 4),
              line([
                animal.sex.label,
                if (_breeds?.labelFor(animal.breedCode) case final breed?) breed,
              ].join(' · ')),
              if (animal.inventory case final inventory?) line(inventory.label),
              if (quality != null &&
                  (quality == RecordQuality.provisional ||
                      quality == RecordQuality.annulled))
                Text(quality.label, style: theme.textTheme.titleSmall),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      const SectionHeading('Trabajo de campo'),
      const SizedBox(height: 8),
      HealthEntryButton(animal: animal),
      WeightEntry(animal: animal),
      ProtectedBirthEntry.forAnimal(animal: animal),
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
      const Divider(height: 1),
      details('Ficha productiva', [
        line('Color: ${_colors?.labelFor(animal.colorCode) ?? 'No disponible'}'),
        if (animal.entryDate case final entryDate?)
          line('Ingreso: ${formatCalendarDate(entryDate)}'),
        for (final text in describeAge(animal, today)) line(text),
        line(switch (animal.stageCode) {
          null when !animal.includesStage => stageWithheldText,
          null => 'Etapa: sin calcular.',
          _ =>
            'Etapa${estimatedStage ? ' (estimada)' : ''}: '
                '${animal.stage?.label ?? 'No disponible'}',
        }),
        if (animal.sex != AnimalSex.male)
          line('Gestación: ${animal.condition?.label ?? 'No disponible'}'),
        if (quality == RecordQuality.complete) line('Ficha completa'),
      ]),
      const Divider(height: 1),
      details('Historial y familia', [
        _birthHistoryEntry(context, animal),
        if (animal.includesMother)
          line('Madre: ${animal.mother == null ? 'sin capturar.' : describeParent(animal.mother!, female: true)}'),
        if (animal.includesFather)
          line('Padre: ${animal.father == null ? 'sin capturar.' : describeParent(animal.father!, female: false)}'),
        _genealogyEntry(context, animal),
      ]),
      const Divider(height: 1),
      details('Datos pendientes', [
        if (animal.includesEvidence && animal.evidenceIds.isEmpty)
          line('Fotografías: ninguna registrada.'),
        if (pending.isEmpty) line('Sin datos faltantes declarados.'),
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
      ]),
      const Divider(height: 1),
      details('Más acciones', [ProducerAnimalTools(animal: animal)]),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        onPressed: _loading ? null : _load,
        icon: const Icon(Icons.refresh),
        label: const Text('Actualizar la ficha'),
      ),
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
