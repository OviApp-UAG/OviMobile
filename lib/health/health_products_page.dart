import 'package:material_ui/material_ui.dart';

import '../ui/field_action_bar.dart';
import '../ui/status_views.dart';
import 'health_product.dart';

/// Catálogo de productos sanitarios (MOB-024).
///
/// Solo quien tiene [canManage] (veterinario autorizado) agrega, edita o
/// desactiva. Los demás solo consultan.
class HealthProductsPage extends StatefulWidget {
  const HealthProductsPage({
    super.key,
    required this.service,
    this.canManage = false,
  });

  final HealthProductService service;
  final bool canManage;

  @override
  State<HealthProductsPage> createState() => _HealthProductsPageState();
}

class _HealthProductsPageState extends State<HealthProductsPage> {
  ProductResult<List<HealthProduct>>? _result;
  bool _showInactive = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _result = null);
    final result = await widget.service.list();
    if (mounted) setState(() => _result = result);
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  String _failureText(ProductResult<Object?> result) => switch (result) {
    ProductOffline() =>
      'Sin conexión. El catálogo se administra en línea; intenta con señal.',
    ProductForbidden() => 'Tu perfil no puede administrar productos.',
    ProductVersionConflict() =>
      'Alguien más cambió este producto. Se recargó la lista.',
    _ => 'No se pudo guardar. Revisa los datos e intenta de nuevo.',
  };

  Future<void> _openForm([HealthProduct? current]) async {
    final saved = await Navigator.of(context).push<HealthProduct>(
      MaterialPageRoute(
        builder: (_) =>
            ProductFormPage(service: widget.service, current: current),
      ),
    );
    if (saved != null) {
      _snack(
        current == null ? 'Producto agregado.' : 'Cambios guardados.',
      );
      await _load();
    }
  }

  Future<void> _toggle(HealthProduct product) async {
    if (product.active) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('¿Desactivar ${product.name}?'),
          content: const Text(
            'Ya no se podrá elegir en nuevas aplicaciones. Las aplicaciones '
            'anteriores no cambian.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Desactivar'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    final result = await widget.service.setActive(
      product,
      active: !product.active,
    );
    if (!mounted) return;
    if (result is ProductOk<HealthProduct>) {
      _snack(product.active ? 'Producto desactivado.' : 'Producto activado.');
      await _load();
    } else {
      _snack(_failureText(result));
      if (result is ProductVersionConflict) await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Productos sanitarios')),
      bottomNavigationBar: widget.canManage
          ? FieldActionBar(
              child: FilledButton.icon(
                onPressed: () => _openForm(),
                icon: const Icon(Icons.add),
                label: const Text('Agregar producto'),
              ),
            )
          : null,
      body: switch (_result) {
        null => const LoadingView(label: 'Cargando productos…'),
        ProductOk(:final value) => _buildList(value),
        final failure => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            StatusPanel(
              kind: StatusKind.error,
              title: 'No se pudo cargar el catálogo.',
              message: _failureText(failure),
              actionLabel: 'Reintentar',
              actionIcon: Icons.refresh,
              onAction: _load,
            ),
          ],
        ),
      },
    );
  }

  Widget _buildList(List<HealthProduct> all) {
    final visible = [
      for (final p in all)
        if (p.active || _showInactive) p,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        const SectionHeading('Catálogo de productos', large: true),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Mostrar inactivos'),
          value: _showInactive,
          onChanged: (v) => setState(() => _showInactive = v),
        ),
        if (visible.isEmpty)
          const StatusPanel(
            kind: StatusKind.empty,
            title: 'No hay productos.',
            message: 'Cuando el veterinario agregue uno, aparecerá aquí.',
          ),
        for (final p in visible) ...[
          const Divider(height: 1),
          Material(
            color: Theme.of(context).colorScheme.surface,
            child: ListTile(
              title: Text(p.name, style: Theme.of(context).textTheme.titleMedium),
              subtitle: Text(
                [
                  p.type.label,
                  'Unidad: ${p.unit}',
                  if (p.concentration != null)
                    'Concentración: ${p.concentration}',
                  if (p.route != null) 'Vía: ${p.route}',
                  if (!p.active) 'Inactivo',
                ].join(' · '),
              ),
              trailing: widget.canManage
                  ? PopupMenuButton<String>(
                      tooltip: 'Opciones de ${p.name}',
                      onSelected: (value) =>
                          value == 'editar' ? _openForm(p) : _toggle(p),
                      itemBuilder: (_) => [
                        if (p.active)
                          const PopupMenuItem(
                            value: 'editar',
                            child: Text('Editar'),
                          ),
                        PopupMenuItem(
                          value: 'activo',
                          child: Text(p.active ? 'Desactivar' : 'Activar'),
                        ),
                      ],
                    )
                  : null,
            ),
          ),
        ],
      ],
    );
  }
}

/// Formulario para agregar un producto o crear su versión siguiente.
class ProductFormPage extends StatefulWidget {
  const ProductFormPage({super.key, required this.service, this.current});

  final HealthProductService service;
  final HealthProduct? current;

  @override
  State<ProductFormPage> createState() => _ProductFormPageState();
}

class _ProductFormPageState extends State<ProductFormPage> {
  late final _name = TextEditingController(text: widget.current?.name);
  late final _ingredient = TextEditingController(
    text: widget.current?.activeIngredient,
  );
  late final _concentration = TextEditingController(
    text: widget.current?.concentration,
  );
  late final _route = TextEditingController(text: widget.current?.route);
  late final _manufacturer = TextEditingController(
    text: widget.current?.manufacturer,
  );
  late final _source = TextEditingController(text: widget.current?.source);
  late ProductType? _type = widget.current?.type;
  late String? _unit = widget.current?.unit;
  Map<String, String> _errors = const {};
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [
      _name,
      _ingredient,
      _concentration,
      _route,
      _manufacturer,
      _source,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  ProductInput get _input => ProductInput(
    name: _name.text,
    type: _type,
    unit: _unit,
    activeIngredient: _ingredient.text,
    concentration: _concentration.text,
    route: _route.text,
    manufacturer: _manufacturer.text,
    source: _source.text,
  );

  Future<void> _save() async {
    final errors = validateProduct(_input);
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;

    setState(() => _saving = true);
    final current = widget.current;
    final result = current == null
        ? await widget.service.create(_input)
        : await widget.service.update(current, _input);
    if (!mounted) return;
    setState(() => _saving = false);

    switch (result) {
      case ProductOk(:final value):
        Navigator.of(context).pop(value);
      case ProductFailed(:final fieldErrors) when fieldErrors.isNotEmpty:
        setState(() => _errors = fieldErrors);
      case ProductOffline():
        _snack(
          'Sin conexión. Tus datos siguen en pantalla; intenta con señal.',
        );
      case ProductForbidden():
        _snack('Tu perfil no puede administrar productos.');
      case ProductVersionConflict():
        _snack('Alguien más cambió este producto. Vuelve a abrirlo.');
      case _:
        _snack('No se pudo guardar. Intenta de nuevo.');
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Widget _field(
    TextEditingController controller,
    String label, {
    String? errorKey,
    String? helper,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        errorText: errorKey == null ? null : _errors[errorKey],
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    return Scaffold(
      appBar: AppBar(
        title: Text(current == null ? 'Agregar producto' : 'Editar producto'),
      ),
      bottomNavigationBar: FieldActionBar(
        child: FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Guardando…' : 'Guardar producto'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionHeading('Datos del producto', large: true),
          const SizedBox(height: 12),
          if (current != null) ...[
            const StatusPanel(
              kind: StatusKind.info,
              title: 'Cambios para futuras aplicaciones',
              message:
                  'Las aplicaciones anteriores conservan los datos que tenían.',
            ),
            const SizedBox(height: 16),
          ],
          _field(_name, 'Nombre', errorKey: 'nombre'),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<ProductType>(
              initialValue: _type,
              decoration: InputDecoration(
                labelText: 'Tipo',
                errorText: _errors['tipo'],
                border: const OutlineInputBorder(),
              ),
              items: [
                for (final t in ProductType.values)
                  DropdownMenuItem(value: t, child: Text(t.label)),
              ],
              onChanged: (v) => setState(() => _type = v),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<String>(
              initialValue: _unit,
              decoration: InputDecoration(
                labelText: 'Unidad de dosis',
                errorText: _errors['unidad'],
                border: const OutlineInputBorder(),
              ),
              items: [
                for (final u in doseUnits)
                  DropdownMenuItem(value: u, child: Text(u)),
              ],
              onChanged: (v) => setState(() => _unit = v),
            ),
          ),
          const SizedBox(height: 8),
          const SectionHeading('Datos opcionales'),
          const SizedBox(height: 8),
          _field(_ingredient, 'Principio activo'),
          _field(
            _concentration,
            'Concentración',
            helper: 'Ejemplo: 200 mg/mL. No se convierten unidades sin ella.',
          ),
          _field(_route, 'Vía'),
          _field(_manufacturer, 'Fabricante'),
          _field(_source, 'Referencia o fuente'),
        ],
      ),
    );
  }
}
