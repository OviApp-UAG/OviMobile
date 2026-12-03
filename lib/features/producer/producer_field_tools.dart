import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../api/operation_id.dart';
import '../../session/session_controller.dart';
import '../../session/session_models.dart';
import '../animals/animal_models.dart';
import '../corral/animal_status.dart' as corral;
import '../corral/animal_status_page.dart';
import '../exits/death_page.dart';
import '../exits/exit_page.dart';
import '../exits/exits.dart' as exit_facts;
import '../ingredients/ingredient_pages.dart';
import '../ingredients/ingredients.dart' as nutrition;
import '../inventory/inventory.dart' as inventory;
import '../inventory/inventory_page.dart';
import '../weaning/weaning_settings_page.dart';
import '../weaning/weaning_page.dart';
import '../weaning/weaning.dart' as weaning;

class ProducerFieldToolsScope extends InheritedWidget {
  const ProducerFieldToolsScope({
    super.key,
    required this.api,
    required super.child,
  });

  final ApiClient? api;

  static ApiClient? clientOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ProducerFieldToolsScope>()
      ?.api;

  static _RanchApi? _current(BuildContext context) {
    final api = clientOf(context);
    if (api == null) return null;
    final session = SessionScope.of(context);
    final current = session.state;
    if (current is! ActiveSession || current.activeMembership == null) {
      return null;
    }
    return _RanchApi(api, session, current.account, current.activeMembership!);
  }

  @override
  bool updateShouldNotify(ProducerFieldToolsScope oldWidget) =>
      oldWidget.api != api;
}

class ProducerRanchTools extends StatelessWidget {
  const ProducerRanchTools({super.key, this.showReferenceTools = true});

  final bool showReferenceTools;

  @override
  Widget build(BuildContext context) {
    final ranch = ProducerFieldToolsScope._current(context);
    if (ranch == null) return const SizedBox.shrink();
    final destinations = <Widget>[
      if (showReferenceTools && ranch.has('animal.read'))
        _ToolButton(
          label: 'Inventario por corte',
          icon: Icons.list_alt,
          open: () => _showInventory(context, ranch),
        ),
      if (showReferenceTools && ranch.has('nutrition.read'))
        _ToolButton(
          label: 'Ingredientes',
          icon: Icons.grass,
          open: () => _open(context, _IngredientsPage(ranch: ranch)),
        ),
      if (showReferenceTools && ranch.has('ranch.read'))
        _ToolButton(
          label: 'Referencia de destete',
          icon: Icons.event,
          open: () => _showWeaningSettings(context, ranch),
        ),
      if (ranch.has('animal.capture') && ranch.has('animal.read'))
        _ToolButton(
          label: 'Destetes pendientes',
          icon: Icons.event_available,
          open: () => _showWeaning(context, ranch),
        ),
    ];
    return _Tools(destinations);
  }
}

class ProducerAnimalTools extends StatelessWidget {
  const ProducerAnimalTools({super.key, required this.animal});

  final AnimalRecord animal;

  @override
  Widget build(BuildContext context) {
    final ranch = ProducerFieldToolsScope._current(context);
    if (ranch == null) return const SizedBox.shrink();
    final alive = animal.inventoryCode == 'ACTIVE';
    return _Tools([
      if (ranch.has('animal.read'))
        _ToolButton(
          label: 'Estado y corral',
          icon: Icons.fence,
          open: () => _showCorral(context, ranch, animal),
        ),
      if (alive && ranch.has('mortality.capture'))
        _ToolButton(
          label: 'Registrar muerte',
          icon: Icons.event_note_outlined,
          open: () => _showDeath(context, ranch, animal),
        ),
      if (alive &&
          (ranch.has('mortality.capture') ||
              ranch.has('movement.confirm') && ranch.has('health.read')))
        _ToolButton(
          label: 'Registrar salida o extravío',
          icon: Icons.logout,
          open: () => _showExit(context, ranch, animal),
        ),
    ]);
  }
}

class _Tools extends StatelessWidget {
  const _Tools(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => children.isEmpty
      ? const SizedBox.shrink()
      : Material(
          color: Theme.of(context).colorScheme.surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, child) in children.indexed) ...[
                if (index > 0) const Divider(),
                child,
              ],
            ],
          ),
        );
}

class _ToolButton extends StatefulWidget {
  const _ToolButton({
    required this.label,
    required this.icon,
    required this.open,
  });

  final String label;
  final IconData icon;
  final Future<void> Function() open;

  @override
  State<_ToolButton> createState() => _ToolButtonState();
}

class _ToolButtonState extends State<_ToolButton> {
  bool _opening = false;

  Future<void> _activate() async {
    setState(() => _opening = true);
    try {
      await widget.open();
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo abrir. Intenta de nuevo.')),
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    minTileHeight: 56,
    onTap: _opening ? null : _activate,
    leading: ExcludeSemantics(child: Icon(widget.icon)),
    title: Text(widget.label),
    subtitle: _opening ? const Text('Abriendo…') : null,
    trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
  );
}

Future<void> _open(BuildContext context, Widget child) =>
    Navigator.of(context)
        .push<void>(MaterialPageRoute<void>(builder: (_) => child));

/// Requests use the account and ranch that opened the screen. Changing
/// selection invalidates an in-flight result before it is used by a widget.
final class _RanchApi {
  _RanchApi(this.api, this.session, this.account, this.membership);

  final ApiClient api;
  final SessionController session;
  final Account account;
  final RanchMembership membership;

  String get path => 'ranches/${membership.ranch.id}/';
  List<(String, String)> get responsibles => [(account.id, account.name)];
  bool has(String permission) => membership.permissions.contains(permission);
  bool get isCurrent {
    final state = session.state;
    return state is ActiveSession &&
        state.account.id == account.id &&
        identical(state.activeMembership, membership);
  }

  Future<ApiSuccess> get(
    String relative, [
    Map<String, String> query = const {},
  ]) async {
    final client = await _client();
    return _success(
      await client.get(_relative(relative, query), canSend: () => isCurrent),
    );
  }

  Future<Map<String, Object?>> write(
    String relative,
    Map<String, Object?> data,
    _WriteIdentity identity,
  ) async {
    final client = await _client();
    return _object(
      _success(
        await client.post(
          '$path$relative',
          body: {'operation_id': identity.forBody(data), ...data},
          canSend: () => isCurrent,
        ),
      ).data,
    );
  }

  Future<List<Map<String, Object?>>> rows(
    String relative, [
    Map<String, String> query = const {},
  ]) async {
    final rows = <Map<String, Object?>>[];
    var page = 1;
    while (true) {
      final response = await get(relative, {
        ...query,
        'page': '$page',
        'page_size': '100',
      });
      rows.addAll(_objects(response.data));
      final pagination = response.meta['pagination'];
      if (pagination is! Map || pagination['total_pages'] is! int) {
        throw const FormatException('Paginación ausente');
      }
      if (page >= (pagination['total_pages'] as int)) return rows;
      page++;
    }
  }

  Future<ApiClient> _client() async =>
      await api.forDelivery(() => isCurrent) ??
      (throw const FormatException('Sesión no disponible'));

  ApiSuccess _success(ApiResult result) {
    if (isCurrent && result is ApiSuccess && result.hasBody) return result;
    throw const FormatException('Respuesta de OviAPI no disponible');
  }

  String _relative(String relative, Map<String, String> query) => Uri(
    path: '$path$relative',
    queryParameters: query.isEmpty ? null : query,
  ).toString();
}

final class _WriteIdentity {
  final _byPayload = <String, String>{};

  String forBody(Map<String, Object?> data) =>
      _byPayload.putIfAbsent(jsonEncode(data), newOperationId);
}

Map<String, Object?> _object(Object? data) => data is Map<String, Object?>
    ? data
    : (throw const FormatException('Respuesta inesperada'));

Iterable<Map<String, Object?>> _objects(Object? data) =>
    data is List ? data.map(_object) : (throw const FormatException());

String _text(Object? data) =>
    data is String && data.isNotEmpty ? data : (throw const FormatException());

int _integer(Object? data) =>
    data is int ? data : (throw const FormatException());

DateTime _date(Object? data) {
  final value = DateTime.tryParse(_text(data));
  if (value == null) throw const FormatException();
  return value;
}

Future<List<corral.CorralOption>> _corrals(_RanchApi ranch) async => [
  for (final row in await ranch.rows('corrals/', {'status': 'ACTIVE'}))
    corral.CorralOption(id: _text(row['id']), name: _text(row['nombre'])),
];

Future<void> _showInventory(BuildContext context, _RanchApi ranch) async {
  final today = await _ranchDay(ranch);
  final corrals = await _corrals(ranch);
  if (!context.mounted || !ranch.isCurrent) return;
  await _open(
    context,
    InventoryPage(
      ranchName: ranch.membership.ranch.name,
      corrals: [for (final item in corrals) (item.id, item.name)],
      canFilterCondition: ranch.has('reproduction.read'),
      today: () => today,
      load: (cut, filters) => _inventory(ranch, cut, filters),
    ),
  );
}

Future<inventory.InventorySnapshot> _inventory(
  _RanchApi ranch,
  DateTime cut,
  inventory.InventoryFilters filters,
) async {
  final query = filters.toQuery(cut);
  final result = _object((await ranch.get('inventory/', query)).data);
  final index = {
    for (final animal in await ranch.rows('animals/', query))
      if (animal['folio'] case final String folio when folio.isNotEmpty)
        _text(animal['id']): folio,
  };
  const keys = {
    inventory.InventoryGroup.alive: 'animales',
    inventory.InventoryGroup.provisional: 'provisionales',
    inventory.InventoryGroup.transferPending: 'transferencia_pendiente',
    inventory.InventoryGroup.possibleDuplicate: 'posibles_duplicados',
    inventory.InventoryGroup.exited: 'salidos',
    inventory.InventoryGroup.lost: 'extraviados',
    inventory.InventoryGroup.dead: 'muertos',
  };
  final excluded = _object(result['no_cuentan']);
  final groups = <inventory.InventoryGroup, List<inventory.InventoryAnimal>>{};
  for (final entry in keys.entries) {
    final source = entry.key == inventory.InventoryGroup.possibleDuplicate
        ? excluded
        : result;
    final ids = source[entry.value];
    if (ids is! List) {
      throw const FormatException('Lista de inventario ausente');
    }
    groups[entry.key] = [
      for (final id in ids.map(_text).toSet())
        inventory.InventoryAnimal(
          id: id,
          folio: index[id] ?? 'Folio no disponible en la lista del corte',
        ),
    ];
  }
  return inventory.InventorySnapshot(
    cut: _date(result['corte']),
    source: inventory.InventorySource.online,
    groups: groups,
  );
}

Future<void> _showDeath(
  BuildContext context,
  _RanchApi ranch,
  AnimalRecord animal,
) async {
  final today = await _ranchDay(ranch);
  if (!context.mounted || !ranch.isCurrent) return;
  final identity = _WriteIdentity();
  await _open(
    context,
    DeathPage(
      animalId: animal.id,
      folio: animal.folio,
      permissions: const {exit_facts.deathCapturePermission},
      responsibles: ranch.responsibles,
      online: true,
      today: () => today,
      onSave: (draft) async {
        await ranch.write('animals/${animal.id}/deaths/', {
          'fecha_efectiva': exit_facts.formatDay(draft.date),
          'responsable_id': draft.responsibleId,
          'causa': draft.cause,
        }, identity);
      },
    ),
  );
}

Future<DateTime> _ranchDay(_RanchApi ranch) async =>
    _date(_object((await ranch.get('inventory/')).data)['corte']);

Future<void> _showExit(
  BuildContext context,
  _RanchApi ranch,
  AnimalRecord animal,
) async {
  final today = await _ranchDay(ranch);
  final allowedTypes = {
    if (ranch.has('movement.confirm') && ranch.has('health.read')) ...{
      exit_facts.ExitType.externalSale,
      exit_facts.ExitType.donation,
    },
    if (ranch.has('mortality.capture')) exit_facts.ExitType.lost,
    if (ranch.has('mortality.capture') && ranch.has('health.read'))
      exit_facts.ExitType.slaughter,
  };
  final alerts = <String, Map<String, Object?>>{};
  if (allowedTypes.any((type) => type != exit_facts.ExitType.lost)) {
    final rows = await ranch.rows('alerts/', {
      'tipo': 'WITHDRAWAL',
      'animal_id': animal.id,
      'fecha_corte': exit_facts.formatDay(today),
    });
    for (final alert in rows) {
      alerts[_text(alert['mensaje'])] = {
        'alerta_id': _text(alert['alerta_id']),
        'version': _integer(alert['version']),
      };
    }
  }
  if (!context.mounted || !ranch.isCurrent) return;
  final identity = _WriteIdentity();
  await _open(
    context,
    ExitPage(
      animalId: animal.id,
      animalVersion: animal.version,
      folio: animal.folio,
      permissions: const {exit_facts.movementPermission},
      responsibles: ranch.responsibles,
      today: () => today,
      allowedTypes: allowedTypes,
      allowDateSelection: false,
      minReasonLength: 10,
      healthAlerts: alerts.keys.toList(),
      onSave: (draft) async {
        final fact = {
          'fecha_efectiva': exit_facts.formatDay(draft.date),
          'motivo': draft.reason,
          'responsable_id': draft.responsibleId,
        };
        if (draft.type == exit_facts.ExitType.lost) {
          await ranch.write(
            'animals/${animal.id}/missing-reports/',
            fact,
            identity,
          );
          return;
        }
        final destination = draft.recipient ?? draft.destination;
        await ranch.write('external-exits/', {
          ...fact,
          'tipo': draft.type.code,
          'animal_ids': [draft.animalId],
          'versiones_origen': [
            {'animal_id': draft.animalId, 'version': draft.animalVersion},
          ],
          if (destination != null)
            'destinatario_externo': {'nombre': destination},
          'alertas_reconocidas': [
            for (final label in draft.acknowledgedAlerts) alerts[label]!,
          ],
        }, identity);
      },
    ),
  );
}

Future<void> _showCorral(
  BuildContext context,
  _RanchApi ranch,
  AnimalRecord animal,
) async {
  final today = await _ranchDay(ranch);
  final data = _object((await ranch.get('animals/${animal.id}/')).data);
  final corrals = await _corrals(ranch);
  if (!context.mounted || !ranch.isCurrent) return;
  final identity = _WriteIdentity();
  var version = _integer(data['version']);
  final corralId = data['corral_id'] as String?;
  final current = corrals.where((item) => item.id == corralId).firstOrNull;
  await _open(
    context,
    AnimalStatusPage(
      animalId: animal.id,
      folio: _text(data['folio']),
      dimensions: _dimensions(data, current),
      corrals: corrals,
      permissions: ranch.has('animal.capture')
          ? const {corral.corralPermission}
          : const {},
      responsibles: ranch.responsibles,
      online: true,
      today: () => today,
      onAssign: (assignment) async {
        final updated = await ranch.write(
          'animals/${animal.id}/corral-assignments/',
          {...assignment.toJson(), 'base_version': version},
          identity,
        );
        version = _integer(updated['version']);
      },
    ),
  );
}

corral.AnimalDimensions _dimensions(
  Map<String, Object?> data,
  corral.CorralOption? location,
) => corral.AnimalDimensions(
  inventory: switch (data['estado_inventario']) {
    'ACTIVE' => corral.InventoryState.active,
    'TRANSFER_PENDING' => corral.InventoryState.transferPending,
    'EXITED' => corral.InventoryState.exited,
    'MISSING' => corral.InventoryState.lost,
    'DEAD' => corral.InventoryState.dead,
    'SLAUGHTERED' => corral.InventoryState.slaughtered,
    'ANNULLED' => corral.InventoryState.annulled,
    _ => corral.InventoryState.unknown,
  },
  stage: switch (data['etapa']) {
    {'etapa': 'SUCKLING'} => corral.Stage.nursing,
    {'etapa': 'REARING'} => corral.Stage.rearing,
    {'etapa': 'YOUNG'} => corral.Stage.young,
    {'etapa': 'ADULT'} => corral.Stage.adult,
    {'etapa': 'OLDER'} => corral.Stage.senior,
    'SUCKLING' => corral.Stage.nursing,
    'REARING' => corral.Stage.rearing,
    'YOUNG' => corral.Stage.young,
    'ADULT' => corral.Stage.adult,
    'OLDER' => corral.Stage.senior,
    _ => null,
  },
  stageEstimated: switch (data['etapa']) {
    {'estimada': true} => true,
    _ => data['edad_estimada'] != null,
  },
  health: switch (data['sanidad']) {
    'NO_ALERT' => corral.HealthState.noAlert,
    'IN_TREATMENT' => corral.HealthState.inTreatment,
    'ISOLATED' => corral.HealthState.isolated,
    'REINTEGRATED' => corral.HealthState.reintegrated,
    _ => corral.HealthState.unknown,
  },
  gestation: switch (data['gestacion']) {
    'NO_DIAGNOSIS' => corral.Gestation.none,
    'EXPOSED' => corral.Gestation.exposed,
    'CONFIRMED' => corral.Gestation.confirmed,
    'ENDED_BY_BIRTH' => corral.Gestation.endedBirth,
    'ENDED_BY_LOSS' => corral.Gestation.endedLoss,
    _ => null,
  },
  aptitude: switch (data['aptitud_reproductiva']) {
    {'aptitud': 'NOT_EVALUATED'} => corral.Aptitude.notEvaluated,
    {'aptitud': 'FIT'} => corral.Aptitude.fit,
    {'aptitud': 'UNFIT'} => corral.Aptitude.unfit,
    {'aptitud': 'REEVALUATION_REQUIRED'} => corral.Aptitude.reevaluate,
    _ => corral.Aptitude.unknown,
  },
  lactation: switch (data['lactancia']) {
    'NURSING' => corral.Lactation.withNursing,
    'ENDED_BY_WEANING' => corral.Lactation.endedByWeaning,
    'NO_ACTIVE_OFFSPRING_REVIEW' => corral.Lactation.noActiveReview,
    'TO_CONFIRM' => corral.Lactation.toConfirm,
    'NO_CYCLE' => corral.Lactation.noCycle,
    _ => null,
  },
  corralId: data['corral_id'] as String?,
  corralName:
      location?.name ??
      (data['corral_id'] != null || !data.containsKey('corral_id')
          ? 'Sin detalle disponible'
          : null),
);

Future<void> _showWeaningSettings(BuildContext context, _RanchApi ranch) async {
  final data = _object((await ranch.get('weaning-settings/')).data);
  if (!context.mounted || !ranch.isCurrent) return;
  final previewIdentity = _WriteIdentity();
  final applyIdentity = _WriteIdentity();
  await _open(
    context,
    WeaningSettingsPage(
      currentDays: _integer(data['dias_referencia']),
      calves: const [],
      permissions: ranch.has('ranch.manage')
          ? const {weaning.weaningConfigurePermission}
          : const {},
      allowExisting: false,
      onApply: (days, applyExisting, reason) async {
        final preview = await ranch.write('weaning-settings/previews/', {
          'dias_referencia': days,
          'aplicar_existentes': applyExisting,
          'motivo': reason,
        }, previewIdentity);
        await ranch.write('weaning-settings/apply/', {
          'preview_id': _text(preview['id']),
          'preview_version': _integer(preview['version']),
        }, applyIdentity);
      },
    ),
  );
}

Future<void> _showWeaning(BuildContext context, _RanchApi ranch) async {
  final today = await _ranchDay(ranch);
  final corrals = await _corrals(ranch);
  final alerts = await ranch.rows('alerts/', {'tipo': 'WEANING'});
  final candidates = <weaning.WeaningCandidate>[];
  final seen = <String>{};
  final notices = <weaning.WeaningAlert>[];
  if (alerts.isNotEmpty) {
    final animals = {
      for (final row in await ranch.rows('animals/')) _text(row['id']): row,
    };
    for (final alert in alerts) {
      final animalId = _text(alert['animal_id']);
      final animal = animals[animalId];
      if (animal == null ||
          animal['fecha_nacimiento'] == null ||
          !seen.add(animalId)) {
        continue;
      }
      final folio = _text(animal['folio']);
      final birth = _date(animal['fecha_nacimiento']);
      final expected = _date(alert['fecha_prevista']);
      candidates.add(
        weaning.WeaningCandidate(
          animalId: animalId,
          folio: folio,
          version: _integer(animal['version']),
          birth: birth,
          referenceDays: DateTime.utc(
            expected.year,
            expected.month,
            expected.day,
          ).difference(DateTime.utc(birth.year, birth.month, birth.day)).inDays,
        ),
      );
      notices.add(
        weaning.WeaningAlert(
          id: _text(alert['id']),
          folio: folio,
          expectedDate: expected,
          moment: switch (alert['momento']) {
            'PROXIMO' => weaning.AlertMoment.upcoming,
            'EN_FECHA' => weaning.AlertMoment.today,
            'PENDIENTE' => weaning.AlertMoment.overdue,
            _ => throw const FormatException('Aviso de destete inesperado'),
          },
        ),
      );
    }
  }
  if (!context.mounted || !ranch.isCurrent) return;
  final identity = _WriteIdentity();
  await _open(
    context,
    WeaningPage(
      motherFolio: '',
      online: true,
      today: () => today,
      calves: candidates,
      alerts: notices,
      corrals: [for (final location in corrals) (location.id, location.name)],
      permissions: const {weaning.weaningCapturePermission},
      responsibles: ranch.responsibles,
      onSave: (choices, date, responsibleId) async {
        await ranch.write('weanings/', {
          'fecha_efectiva': weaning.formatDay(date),
          'responsable_id': responsibleId,
          'crias': [
            for (final choice in choices)
              {...choice.toJson()}..removeWhere(
                (key, value) => key == 'corral_id' && value == null,
              ),
          ],
        }, identity);
      },
    ),
  );
}

class _IngredientsPage extends StatefulWidget {
  const _IngredientsPage({required this.ranch});

  final _RanchApi ranch;

  @override
  State<_IngredientsPage> createState() => _IngredientsPageState();
}

class _IngredientsPageState extends State<_IngredientsPage> {
  late Future<Map<String, List<nutrition.IngredientVersion>>> _list = _load();

  Future<Map<String, List<nutrition.IngredientVersion>>> _load() async {
    final groups = <String, List<nutrition.IngredientVersion>>{};
    for (final data in await widget.ranch.rows('ingredients/')) {
      final ingredient = _ingredient(data);
      (groups[ingredient.id] ??= []).add(ingredient);
    }
    for (final versions in groups.values) {
      versions.sort((a, b) => a.version.compareTo(b.version));
    }
    return groups;
  }

  void _reload() {
    if (mounted && widget.ranch.isCurrent) setState(() => _list = _load());
  }

  Future<void> _add() async {
    final identity = _WriteIdentity();
    await _open(
      context,
      IngredientFormPage(
        onSubmit: (draft) async {
          await widget.ranch.write('ingredients/', draft.toJson(), identity);
          _reload();
        },
      ),
    );
  }

  Future<void> _openIngredient(
    List<nutrition.IngredientVersion> versions,
  ) async {
    final current = versions.last;
    final identity = _WriteIdentity();
    await _open(
      context,
      IngredientVersionsPage(
        versions: versions,
        permissions: widget.ranch.has('nutrition.manage_draft')
            ? const {nutrition.nutritionManagePermission}
            : const {},
        onNewVersion: (draft) async {
          await widget.ranch.write('ingredients/${current.id}/versions/', {
            ...draft.toJson(),
            'base_version': current.version,
          }, identity);
          _reload();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ingredientes')),
    body: FutureBuilder(
      future: _list,
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return Center(
            child: snapshot.hasError
                ? TextButton(
                    onPressed: _reload,
                    child: const Text('Reintentar consulta'),
                  )
                : const CircularProgressIndicator(),
          );
        }
        final groups = snapshot.data!.values;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.ranch.has('nutrition.manage_draft'))
              OutlinedButton.icon(
                onPressed: _add,
                icon: const Icon(Icons.add),
                label: const Text('Registrar ingrediente'),
              ),
            if (groups.isEmpty) const ListTile(title: Text('Sin ingredientes')),
            for (final versions in groups)
              ListTile(
                title: Text(versions.last.name),
                subtitle: Text('Versión ${versions.last.version}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openIngredient(versions),
              ),
          ],
        );
      },
    ),
  );
}

double? _number(Object? value) =>
    value is num ? value.toDouble() : double.tryParse(value?.toString() ?? '');

nutrition.IngredientVersion _ingredient(Map<String, Object?> row) =>
    nutrition.IngredientVersion(
      id: _text(row['id']),
      version: _integer(row['version']),
      name: _text(row['nombre']),
      purchaseUnit: _text(row['unidad_compra']),
      kgPerUnit:
          _number(row['kg_por_unidad']) ??
          (throw const FormatException('Conversión no disponible')),
      source: _text(row['fuente']),
      sourceDate: _date(row['fecha_fuente']),
      priceMxnKg: _number(row['precio_mxn_kg_tco']),
      dryMatter: _number(row['fraccion_ms']),
      status: row['activo'] == true
          ? nutrition.IngredientStatus.draft
          : nutrition.IngredientStatus.inactive,
      analysis: row['analisis'] == null
          ? null
          : [
              for (final data in _objects(row['analisis']))
                nutrition.NutrientValue(
                  code: _text(data['nutriente_codigo']),
                  unit: _text(data['unidad']),
                  base: _text(data['base']),
                  value:
                      _number(data['valor']) ?? (throw const FormatException()),
                ),
            ],
    );
