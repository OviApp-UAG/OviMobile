import 'package:material_ui/material_ui.dart';

import '../../ui/status_views.dart';
import 'inventory.dart';

typedef InventoryLoader = Future<InventorySnapshot> Function(
  DateTime cut,
  InventoryFilters filters,
);

/// Consulta del inventario por fecha de corte (MOB-034).
///
/// No está en el menú: recibe cómo cargar los datos por constructor. El
/// cargador decide si responde la API o la copia sin conexión, y la pantalla
/// lo deja claro.
class InventoryPage extends StatefulWidget {
  const InventoryPage({
    super.key,
    required this.ranchName,
    required this.load,
    this.corrals = const [],
    this.today,
    this.canFilterCondition = true,
  });

  final String ranchName;
  final InventoryLoader load;

  /// (id, nombre) de los corrales del rancho, para filtrar.
  final List<(String, String)> corrals;
  final DateTime Function()? today;
  final bool canFilterCondition;

  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  late DateTime _cut = _today();
  InventoryFilters _filters = const InventoryFilters();
  InventorySnapshot? _snapshot;
  bool _loading = true;
  bool _failed = false;
  int _request = 0;

  DateTime _today() {
    final n = (widget.today ?? DateTime.now)();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final snapshot = await widget.load(_cut, _filters);
      if (!mounted || request != _request) return;
      setState(() {
        _snapshot = snapshot;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _pickCut() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _cut,
      firstDate: DateTime(2000),
      lastDate: _today(),
    );
    if (picked == null || !mounted) return;
    _cut = picked;
    await _reload();
  }

  void _setFilter(InventoryFilters filters) {
    _filters = filters;
    _reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Inventario por fecha')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SectionHeading(widget.ranchName, large: true),
        const SizedBox(height: 8),
        FieldActionTile(
          onTap: _pickCut,
          icon: Icons.event_outlined,
          label: 'Fecha de corte',
          detail: '${_cut.day}/${_cut.month}/${_cut.year}',
        ),
        const Divider(height: 1),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          leading: const Icon(Icons.tune),
          title: const Text('Filtrar inventario'),
          children: [
            _Filter(
              label: 'Sexo',
              value: _filters.sex,
              options: sexOptions,
              onChanged: (v) => _setFilter(_filters.copyWith(sex: () => v)),
            ),
            _Filter(
              label: 'Etapa',
              value: _filters.stage,
              options: stageOptions,
              onChanged: (v) => _setFilter(_filters.copyWith(stage: () => v)),
            ),
            if (widget.canFilterCondition)
              _Filter(
                label: 'Gestación',
                value: _filters.condition,
                options: conditionOptions,
                onChanged: (v) => _setFilter(_filters.copyWith(condition: () => v)),
              ),
            if (widget.corrals.isNotEmpty)
              _Filter(
                label: 'Corral',
                value: _filters.corralId,
                options: widget.corrals,
                onChanged: (v) => _setFilter(_filters.copyWith(corralId: () => v)),
              ),
            _Filter(
              label: 'Calidad del registro',
              value: _filters.recordStatus,
              options: recordStatusOptions,
              onChanged: (v) =>
                  _setFilter(_filters.copyWith(recordStatus: () => v)),
            ),
          ],
        ),
        const Divider(height: 1),
        const SizedBox(height: 16),
        const SectionHeading('Ovinos por grupo'),
        ..._body(),
      ],
    ),
  );

  List<Widget> _body() {
    if (_loading) return const [LoadingView(label: 'Cargando inventario')];
    if (_failed) {
      return [
        StatusPanel(
          kind: StatusKind.error,
          title: 'No se pudo cargar el inventario.',
          message: 'Revisa la conexión e intenta de nuevo.',
          actionLabel: 'Reintentar',
          onAction: _reload,
        ),
      ];
    }
    final s = _snapshot!;
    return [
      if (s.isOfflineCopy) _OfflineBanner(snapshot: s),
      for (final group in InventoryGroup.values)
        _GroupTile(group: group, animals: s.listOf(group)),
      const SizedBox(height: 8),
      Text(
        'Los movimientos posteriores a la fecha de corte quedan fuera.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ];
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({required this.snapshot});

  final InventorySnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final at = snapshot.copiedAt;
    final when = at == null
        ? 'fecha desconocida'
        : '${at.day}/${at.month}/${at.year} '
              '${at.hour.toString().padLeft(2, '0')}:'
              '${at.minute.toString().padLeft(2, '0')}';
    final quality = snapshot.complete ? 'completa' : 'parcial';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: StatusPanel(
        kind: StatusKind.warning,
        title: 'Copia sin conexión del $when · $quality',
        message: snapshot.complete
            ? 'No es el inventario actualizado. Puede haber cambios que aún '
                  'no llegan al teléfono.'
            : 'No es el inventario actualizado y solo trae una parte del '
                  'rancho; no representa el total.',
      ),
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.group, required this.animals});

  final InventoryGroup group;
  final List<InventoryAnimal> animals;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    key: ValueKey(group),
    tilePadding: EdgeInsets.only(left: group.isSubsetOfAlive ? 16 : 0),
    title: Text(group.label),
    trailing: Text(
      '${animals.length}',
      style: Theme.of(context).textTheme.titleMedium,
    ),
    children: [
      if (animals.isEmpty)
        const ListTile(title: Text('Sin animales en este grupo.'))
      else
        for (final a in animals)
          ListTile(
            dense: true,
            title: Text(a.folio),
            subtitle: a.note == null ? null : Text(a.note!),
          ),
    ],
  );
}

class _Filter extends StatelessWidget {
  const _Filter({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String? value;
  final List<(String, String)> options;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: DropdownButtonFormField<String?>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem<String?>(value: null, child: Text('Todos')),
        for (final o in options)
          DropdownMenuItem<String?>(value: o.$1, child: Text(o.$2)),
      ],
      onChanged: onChanged,
    ),
  );
}
