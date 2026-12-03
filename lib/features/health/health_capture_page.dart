/// Captura de una aplicación sanitaria, individual o por lote (MOB-025).
///
/// Dos pasos en la misma pantalla: el formulario y «Revisa antes de
/// confirmar». Al pasar a la revisión la captura se congela en un
/// [HealthCapture] inmutable: lo que la persona ve ahí (a quién se aplicó, a
/// quién se excluyó y por qué, la cantidad y su unidad, quién aplicó y
/// quién transcribe) es exactamente lo que se envía.
///
/// Nada viene marcado: ni animales, ni producto, ni unidad, ni responsable.
/// La aplicación no calcula ni sugiere dosis, retiros ni próximas fechas.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../session/session_models.dart';
import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';
import '../animals/animal_fields.dart';
import '../animals/animal_service.dart';
import 'health_grants.dart';
import 'health_models.dart';
import 'health_service.dart';
import 'pending_health_captures.dart';

/// Lo que devuelve la pantalla al cerrarse tras confirmar.
typedef HealthCaptureOutcome = ({
  HealthCapture capture,
  HealthSubmitResult result,
});

/// Texto del botón que lleva a la revisión.
const String reviewCaptureLabel = 'Revisar antes de confirmar';

/// Texto del botón que confirma y envía.
const String confirmCaptureLabel = 'Confirmar y enviar';

class HealthCapturePage extends StatefulWidget {
  const HealthCapturePage({
    super.key,
    required this.kind,
    required this.account,
    required this.membership,
    required this.service,
    required this.animals,
    required this.captures,
    this.initialAnimal,
    this.today,
  });

  final HealthCaptureKind kind;

  /// Cuenta en sesión: es quien transcribe.
  final Account account;

  /// Vínculo activo: rancho y concesiones de esta captura.
  final RanchMembership membership;
  final HealthService service;

  /// Consulta de animales del rancho (MOB-010), para elegirlos por folio.
  final AnimalService animals;
  final PendingHealthCaptures captures;
  final CaptureAnimal? initialAnimal;

  /// Reloj para las pruebas; por omisión, el del teléfono.
  final DateTime Function()? today;

  @override
  State<HealthCapturePage> createState() => _HealthCapturePageState();
}

/// Marca de un animal en la selección del lote.
final class _Member {
  _Member(this.animal);

  final CaptureAnimal animal;

  /// `null`: sin marcar. `true`: se aplicó. `false`: excluido.
  bool? applied;
  final TextEditingController reason = TextEditingController();
}

class _HealthCapturePageState extends State<HealthCapturePage> {
  final _scroll = ScrollController();
  final _folio = TextEditingController();
  final _date = TextEditingController();
  final _productSearch = TextEditingController();
  final _quantity = TextEditingController();
  final _route = TextEditingController();
  final _reason = TextEditingController();
  final _nextDate = TextEditingController();
  final _withdrawalMeat = TextEditingController();
  final _withdrawalMilk = TextEditingController();

  /// Animal de la aplicación individual.
  CaptureAnimal? _animal;

  /// Animales visibles en la selección del lote, en el orden en que se
  /// cargaron o se buscaron, con su marca.
  final List<_Member> _members = [];
  int _animalsPage = 0;
  bool _animalsHaveMore = false;
  bool _loadingAnimals = false;
  bool _loadingInitialAnimal = false;
  String? _initialAnimalMessage;
  String? _animalsProblem;
  bool _searching = false;
  String? _folioMessage;

  HealthProductsResult? _products;
  bool _loadingProducts = false;
  HealthProductOption? _product;
  String? _unit;

  ApplicatorsResult? _applicators;
  Applicator? _responsible;

  Map<HealthField, String> _errors = const {};
  Map<String, String> _exclusionErrors = const {};
  List<String> _general = const [];

  /// `true` si los errores visibles vienen de un rechazo del servidor (la
  /// captura sí se envió); `false` si son de la validación local.
  bool _serverRejected = false;
  HealthCaptureFailed? _failure;

  /// Captura congelada que se está revisando; `null` en el formulario.
  HealthCapture? _review;
  bool _submitting = false;

  bool get _isBatch => widget.kind == HealthCaptureKind.batch;
  String get _ranchId => widget.membership.ranch.id;

  /// El retiro solo se ofrece con la concesión de validación clínica, sea
  /// cual sea el perfil.
  bool get _canValidateClinical =>
      widget.membership.permissions.contains(healthValidateClinicalPermission);

  CalendarDate get _today =>
      CalendarDate.fromDateTime((widget.today ?? DateTime.now)());

  Applicator get _self => Applicator(
    userId: widget.account.id,
    label: 'Yo: ${widget.account.name}',
  );

  @override
  void initState() {
    super.initState();
    // Las cargas iniciales marcan su indicador sin `setState`: todavía no
    // hay un primer cuadro que reconstruir.
    _loadingProducts = true;
    unawaited(_fetchProducts());
    unawaited(_loadApplicators());
    final initial = widget.initialAnimal;
    if (!_isBatch && initial != null) {
      _loadingInitialAnimal = true;
      unawaited(_resolveInitialAnimal(initial));
    }
    if (_isBatch) {
      _loadingAnimals = true;
      unawaited(_fetchAnimals());
    }
  }

  @override
  void dispose() {
    for (final member in _members) {
      member.reason.dispose();
    }
    for (final controller in [
      _folio,
      _date,
      _productSearch,
      _quantity,
      _route,
      _reason,
      _nextDate,
      _withdrawalMeat,
      _withdrawalMilk,
    ]) {
      controller.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadProducts() {
    setState(() => _loadingProducts = true);
    return _fetchProducts();
  }

  Future<void> _fetchProducts() async {
    final result = await widget.service.listProducts(name: _productSearch.text);
    if (!mounted) return;
    setState(() {
      _loadingProducts = false;
      _products = result;
      // El producto elegido se conserva solo si sigue en la lista visible.
      if (result is HealthProductsLoaded) {
        final chosen = _product;
        _product = chosen == null
            ? null
            : result.products
                  .where(
                    (item) =>
                        item.id == chosen.id && item.version == chosen.version,
                  )
                  .firstOrNull;
      }
    });
  }

  Future<void> _loadApplicators() async {
    final result = await widget.service.loadApplicators(
      ranchId: _ranchId,
      accountId: widget.account.id,
    );
    if (mounted) setState(() => _applicators = result);
  }

  Future<void> _loadAnimals() async {
    if (_loadingAnimals) return;
    setState(() {
      _loadingAnimals = true;
      _animalsProblem = null;
    });
    await _fetchAnimals();
  }

  Future<void> _fetchAnimals() async {
    final result = await widget.animals.listAnimals(
      ranchId: _ranchId,
      page: _animalsPage + 1,
      pageSize: maxAnimalPageSize,
    );
    if (!mounted) return;
    setState(() {
      _loadingAnimals = false;
      switch (result) {
        case AnimalListLoaded(:final animals, :final pagination):
          _animalsPage = pagination.page;
          _animalsHaveMore = pagination.hasNext;
          for (final animal in animals) {
            _addMember(CaptureAnimal(id: animal.id, folio: animal.folio));
          }
        case AnimalListFailed(:final message):
          _animalsProblem = '${message.title} ${message.action}';
      }
    });
  }

  Future<void> _resolveInitialAnimal(CaptureAnimal initial) async {
    final result = await widget.animals.listAnimals(
      ranchId: _ranchId,
      folio: initial.folio,
    );
    if (!mounted) return;
    setState(() {
      _loadingInitialAnimal = false;
      switch (result) {
        case AnimalListLoaded(:final animals):
          final matching = animals
              .where(
                (item) => item.id.toLowerCase() == initial.id.toLowerCase(),
              )
              .firstOrNull;
          if (matching == null) {
            _initialAnimalMessage =
                'No encontramos este ovino en el rancho. Búscalo por folio.';
          } else {
            _animal = CaptureAnimal(id: matching.id, folio: matching.folio);
          }
        case AnimalListFailed():
          _initialAnimalMessage = 'No se pudo comprobar el ovino. Búscalo por folio para continuar.';
      }
    });
  }

  /// Agrega [animal] a la lista del lote si no estaba. Nunca lo marca.
  void _addMember(CaptureAnimal animal) {
    final known = _members.any(
      (member) => member.animal.id.toLowerCase() == animal.id.toLowerCase(),
    );
    if (!known) _members.add(_Member(animal));
  }

  Future<void> _searchFolio() async {
    final text = _folio.text;
    if (!isValidFolio(text)) {
      setState(() => _folioMessage = folioFormatMessage);
      return;
    }
    setState(() {
      _searching = true;
      _folioMessage = null;
    });
    final result = await widget.animals.listAnimals(
      ranchId: _ranchId,
      folio: text,
    );
    if (!mounted) return;
    setState(() {
      _searching = false;
      switch (result) {
        case AnimalListLoaded(:final animals) when animals.isEmpty:
          _folioMessage =
              'No hay un animal con el folio ${trimFolio(text)} en este '
              'rancho.';
        case AnimalListLoaded(:final animals):
          final found = CaptureAnimal(
            id: animals.first.id,
            folio: animals.first.folio,
          );
          if (_isBatch) {
            _addMember(found);
            _folioMessage =
                'El folio ${found.folio} está en la lista. Márcalo como '
                'aplicado o excluido.';
          } else {
            _animal = found;
            _errors = Map.of(_errors)..remove(HealthField.animal);
          }
          _folio.clear();
        case AnimalListFailed(:final message):
          _folioMessage = '${message.title} ${message.action}';
      }
    });
  }

  Future<void> _pickDate(
    TextEditingController controller,
    HealthField field, {
    required bool allowFuture,
  }) async {
    final today = _today.toLocalDateTime();
    final current = CalendarDate.tryParse(controller.text.trim());
    final picked = await showDatePicker(
      context: context,
      initialDate: current != null && (allowFuture || !current.isAfter(_today))
          ? current.toLocalDateTime()
          : today,
      firstDate: DateTime(1900),
      lastDate: allowFuture ? DateTime(today.year + 10, 12, 31) : today,
    );
    if (picked != null && mounted) {
      setState(() {
        controller.text = CalendarDate.fromDateTime(picked).toWire();
        _errors = Map.of(_errors)..remove(field);
      });
    }
  }

  HealthCaptureInput _input() => HealthCaptureInput(
    kind: widget.kind,
    animal: _animal,
    members: [
      for (final member in _members)
        if (member.applied case final applied?)
          MemberMark(
            animal: member.animal,
            applied: applied,
            exclusionReason: member.reason.text,
          ),
    ],
    date: _date.text,
    product: _product,
    quantity: _quantity.text,
    unit: _unit,
    route: _route.text,
    reason: _reason.text,
    responsible: _responsible,
    nextDate: _nextDate.text,
    // Sin la concesión, el retiro no se captura ni viaja.
    withdrawalMeat: _canValidateClinical ? _withdrawalMeat.text : '',
    withdrawalMilk: _canValidateClinical ? _withdrawalMilk.text : '',
  );

  void _goToReview() {
    final validation = validateHealthInput(
      _input(),
      today: _today,
      canValidateClinical: _canValidateClinical,
      ranchId: _ranchId,
      transcriberName: widget.account.name,
    );
    setState(() {
      _errors = validation.errors;
      _exclusionErrors = validation.exclusionErrors;
      _general = const [];
      _serverRejected = false;
      _failure = null;
      _review = validation.capture;
    });
    _scrollToTop();
  }

  Future<void> _confirm() async {
    final capture = _review;
    if (capture == null || _submitting) return;
    setState(() => _submitting = true);
    HealthSubmitResult result;
    try {
      result = await widget.captures.submit(
        widget.service,
        accountId: widget.account.id,
        capture: capture,
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
    if (!mounted) return;
    switch (result) {
      case HealthCaptureRejected(:final fieldMessages, :final generalMessages):
        // El servidor no aplicó nada. Se vuelve al formulario con lo
        // capturado; el siguiente envío es otra operación.
        setState(() {
          _review = null;
          _errors = fieldMessages;
          _general = generalMessages;
          _serverRejected = true;
        });
        _scrollToTop();
      case HealthCaptureFailed(kind: HealthFailureKind.knownRejection):
        setState(() {
          _review = null;
          _failure = result as HealthCaptureFailed;
        });
        _scrollToTop();
      default:
        // Registrada, en revisión, en conflicto o conservada como
        // pendiente: «Sanidad» dice cuál.
        Navigator.of(context)
            .pop<HealthCaptureOutcome>((capture: capture, result: result));
    }
  }

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  bool get _hasData =>
      _animal != null ||
      _members.any((member) => member.applied != null) ||
      _product != null ||
      [
        _date,
        _quantity,
        _route,
        _reason,
        _nextDate,
        _withdrawalMeat,
        _withdrawalMilk,
      ].any((controller) => controller.text.trim().isNotEmpty);

  Future<void> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Salir sin guardar?'),
        content: const Text(
          'Lo que capturaste en esta pantalla se perderá. Todavía no se ha '
          'enviado nada.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Seguir capturando'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Salir'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final review = _review;
    return PopScope<Object?>(
      canPop: !_submitting && !_hasData,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _submitting) return;
        if (review != null) {
          setState(() => _review = null);
        } else {
          unawaited(_confirmLeave());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _isBatch ? 'Aplicación por lote' : 'Aplicación individual',
          ),
        ),
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  children: review == null ? _formView() : _reviewView(review),
                ),
              ),
              FieldActionBar(
                child: review == null
                    ? FilledButton(
                        onPressed: _goToReview,
                        child: const Text(reviewCaptureLabel),
                      )
                    : FilledButton.icon(
                        onPressed: _submitting ? null : _confirm,
                        icon: const Icon(Icons.send_outlined),
                        label: Text(
                          _submitting ? 'Enviando…' : confirmCaptureLabel,
                        ),
                      ),
                supporting: review == null
                    ? null
                    : TextButton(
                        onPressed: _submitting
                            ? null
                            : () => setState(() => _review = null),
                        child: const Text('Corregir'),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- revisión

  List<Widget> _reviewView(HealthCapture capture) {
    final theme = Theme.of(context);
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.titleSmall),
            Text(value, style: theme.textTheme.bodyLarge),
            const Divider(height: 16),
          ],
        ),
      ),
    );
    return [
      const SectionHeading('Revisa antes de confirmar', large: true),
      const SizedBox(height: 12),
      row('Producto', capture.product.name),
      row('Cantidad', '${capture.quantity.format()} ${capture.unit}'),
      if (capture.kind == HealthCaptureKind.individual)
        row('Animal', 'Folio ${capture.animal!.folio}')
      else ...[
        SectionHeading('Se aplicó a ${_count(capture.included.length)}'),
        const SizedBox(height: 4),
        for (final animal in capture.included)
          Text('Folio ${animal.folio}', style: theme.textTheme.bodyLarge),
        const SizedBox(height: 12),
        SectionHeading(
          capture.excluded.isEmpty
              ? 'Sin animales excluidos'
              : 'Excluidos: ${_count(capture.excluded.length)}',
        ),
        const SizedBox(height: 4),
        for (final exclusion in capture.excluded)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              'Folio ${exclusion.animal.folio}. Motivo: ${exclusion.reason}',
              style: theme.textTheme.bodyLarge,
            ),
          ),
        if (capture.excluded.isNotEmpty)
          Text(
            'A los excluidos no se les registra la aplicación.',
            style: theme.textTheme.bodyMedium,
          ),
        const SizedBox(height: 16),
      ],
      row('Fecha de la aplicación', capture.effectiveDate.toWire()),
      row('Tipo de producto', capture.product.typeLabel),
      row('Vía', capture.route),
      row('Motivo', capture.reason),
      row('Aplicó', capture.responsible.label),
      row('Transcribe', '${capture.transcriberName} (tu cuenta)'),
      row(
        'Próxima aplicación',
        capture.nextDate?.toWire() ?? 'No corresponde otra aplicación.',
      ),
      row('Periodo de retiro', _withdrawalText(capture)),
      const SizedBox(height: 8),
      Text(
        'Es una captura: no queda validada por un profesional.',
        style: theme.textTheme.bodyMedium,
      ),
    ];
  }

  static String _count(int total) =>
      total == 1 ? '1 animal' : '$total animales';

  static String _withdrawalText(HealthCapture capture) {
    String days(int? value) => switch (value) {
      null => 'no verificado',
      1 => '1 día',
      _ => '$value días',
    };
    return 'Carne: ${days(capture.withdrawalMeatDays)}. '
        'Leche: ${days(capture.withdrawalMilkDays)}.';
  }

  // -------------------------------------------------------------- formulario

  List<Widget> _formView() {
    final failure = _failure;
    final hasErrors =
        _errors.isNotEmpty ||
        _exclusionErrors.isNotEmpty ||
        _general.isNotEmpty;
    return [
      if (failure != null) ...[
        StatusPanel(
          kind: StatusKind.error,
          title: failure.message.title,
          message: failure.message.action,
          supportReference: failure.supportReference,
          liveRegion: true,
        ),
        const SizedBox(height: 16),
      ] else if (hasErrors) ...[
        StatusPanel(
          kind: StatusKind.error,
          title: _serverRejected
              ? 'El servidor rechazó la captura. No se registró nada.'
              : 'Hay datos por corregir. No se envió nada.',
          message: _general.isEmpty
              ? 'Revisa los datos marcados.'
              : _general.join('\n'),
          liveRegion: true,
        ),
        const SizedBox(height: 16),
      ],
      ..._animalSection(),
      const SizedBox(height: 24),
      const SectionHeading('Datos de la aplicación'),
      const SizedBox(height: 12),
      _dateField(
        controller: _date,
        field: HealthField.date,
        label: 'Fecha de la aplicación (AAAA-MM-DD)',
        pickLabel: 'Elegir la fecha de la aplicación',
        allowFuture: false,
      ),
      const SizedBox(height: 16),
      ..._productSection(),
      const SizedBox(height: 16),
      _textField(
        controller: _quantity,
        field: HealthField.quantity,
        label: 'Cantidad aplicada',
        helper: 'Número mayor que cero, con hasta 3 decimales.',
        keyboard: const TextInputType.numberWithOptions(decimal: true),
      ),
      const SizedBox(height: 16),
      DropdownButtonFormField<String>(
        // Las unidades dependen del producto: al cambiarlo se reconstruye.
        key: ValueKey('unidad-${_product?.id}-${_product?.version}'),
        initialValue: _unit,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: 'Unidad de la cantidad',
          errorText: _errors[HealthField.unit],
          errorMaxLines: 3,
          border: const OutlineInputBorder(),
        ),
        items: [
          for (final unit in unitOptionsFor(_product))
            DropdownMenuItem(value: unit, child: Text(unit)),
        ],
        onChanged: (value) => setState(() {
          _unit = value;
          _errors = Map.of(_errors)..remove(HealthField.unit);
        }),
      ),
      const SizedBox(height: 16),
      _textField(
        controller: _route,
        field: HealthField.route,
        label: 'Vía de aplicación',
      ),
      const SizedBox(height: 16),
      _textField(
        controller: _reason,
        field: HealthField.reason,
        label: 'Motivo de la aplicación',
        helper: 'De 10 a 1,000 caracteres.',
        lines: 3,
      ),
      const SizedBox(height: 24),
      const Divider(height: 1),
      const SizedBox(height: 16),
      const SectionHeading('Seguimiento'),
      const SizedBox(height: 12),
      ..._responsibleSection(),
      const SizedBox(height: 12),
      _dateField(
        controller: _nextDate,
        field: HealthField.nextDate,
        label: 'Próxima aplicación (opcional)',
        pickLabel: 'Elegir la fecha de la próxima aplicación',
        helper: 'Déjala vacía si no corresponde otra aplicación.',
        allowFuture: true,
      ),
      const SizedBox(height: 16),
      ..._withdrawalSection(),
    ];
  }

  Widget _textField({
    required TextEditingController controller,
    required HealthField field,
    required String label,
    String? helper,
    TextInputType? keyboard,
    int lines = 1,
  }) => TextField(
    controller: controller,
    keyboardType: keyboard,
    minLines: lines,
    maxLines: lines,
    onChanged: (_) {
      if (_errors.containsKey(field)) {
        setState(() => _errors = Map.of(_errors)..remove(field));
      }
    },
    decoration: InputDecoration(
      labelText: label,
      helperText: helper,
      helperMaxLines: 3,
      errorText: _errors[field],
      errorMaxLines: 4,
      border: const OutlineInputBorder(),
    ),
  );

  Widget _dateField({
    required TextEditingController controller,
    required HealthField field,
    required String label,
    required String pickLabel,
    required bool allowFuture,
    String? helper,
  }) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: _textField(
          controller: controller,
          field: field,
          label: label,
          helper: helper,
          keyboard: TextInputType.datetime,
        ),
      ),
      const SizedBox(width: 8),
      IconButton(
        tooltip: pickLabel,
        onPressed: () => _pickDate(controller, field, allowFuture: allowFuture),
        icon: const Icon(Icons.event),
      ),
    ],
  );

  List<Widget> _folioSearch(String label) => [
    TextField(
      controller: _folio,
      textCapitalization: TextCapitalization.characters,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _searchFolio(),
      decoration: InputDecoration(
        labelText: label,
        helperText: 'Folio exacto; se ignoran mayúsculas.',
        helperMaxLines: 3,
        border: const OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 8),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton.icon(
        onPressed: _searching ? null : _searchFolio,
        icon: const Icon(Icons.search),
        label: Text(_searching ? 'Buscando…' : 'Buscar animal'),
      ),
    ),
    if (_folioMessage case final message?) ...[
      const SizedBox(height: 8),
      Semantics(liveRegion: true, child: Text(message)),
    ],
  ];

  List<Widget> _animalSection() {
    final theme = Theme.of(context);
    if (!_isBatch) {
      final animal = _animal;
      return [
        const SectionHeading('Animal'),
        const SizedBox(height: 12),
        if (animal != null) ...[
          Text('Folio ${animal.folio}', style: theme.textTheme.titleMedium),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => setState(() => _animal = null),
              child: const Text('Cambiar de animal'),
            ),
          ),
        ] else if (_loadingInitialAnimal) ...[
          const LoadingView(label: 'Comprobando el ovino…'),
        ] else ...[
          if (_initialAnimalMessage case final message?)
            StatusPanel(
              kind: StatusKind.warning,
              title: message,
              message: 'Comprueba el folio antes de registrar la aplicación.',
            ),
          ..._folioSearch('Folio del animal'),
          if (_errors[HealthField.animal] case final error?) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          ],
        ],
      ];
    }
    final applied = _members.where((m) => m.applied == true).length;
    final excluded = _members.where((m) => m.applied == false).length;
    return [
      const SectionHeading('Animales del lote'),
      const SizedBox(height: 8),
      Text(
        'Marca a cada animal al que sí se le aplicó. Si a alguno del grupo '
        'no se le aplicó, exclúyelo con su motivo. Ninguno viene marcado.',
        style: theme.textTheme.bodyLarge,
      ),
      const SizedBox(height: 12),
      ..._folioSearch('Agregar un animal por folio'),
      const SizedBox(height: 12),
      Semantics(
        liveRegion: true,
        child: Text(
          'Aplicados: $applied. Excluidos: $excluded.',
          style: theme.textTheme.titleMedium,
        ),
      ),
      if (_errors[HealthField.members] case final error?) ...[
        const SizedBox(height: 4),
        Semantics(
          liveRegion: true,
          child: Text(error, style: TextStyle(color: theme.colorScheme.error)),
        ),
      ],
      const SizedBox(height: 8),
      for (final member in _members) _memberRow(member),
      if (_loadingAnimals)
        const LoadingView(label: 'Consultando los animales…')
      else if (_animalsProblem case final problem?)
        StatusPanel(
          kind: StatusKind.error,
          title: 'No se pudo consultar la lista de animales.',
          message: problem,
          actionLabel: 'Reintentar',
          actionIcon: Icons.refresh,
          onAction: _loadAnimals,
        )
      else if (_animalsHaveMore)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            onPressed: _loadAnimals,
            child: const Text('Cargar más animales'),
          ),
        )
      else if (_members.isEmpty)
        const StatusPanel(
          kind: StatusKind.empty,
          title: 'Este rancho no tiene animales para mostrar.',
          message: 'Registra los animales antes de capturar un lote.',
        ),
    ];
  }

  Widget _memberRow(_Member member) {
    final folio = member.animal.folio;
    void mark(bool applied, bool selected) => setState(() {
      member.applied = selected ? applied : null;
      _errors = Map.of(_errors)..remove(HealthField.members);
      _exclusionErrors = Map.of(_exclusionErrors)..remove(member.animal.id);
    });
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Folio $folio', style: Theme.of(context).textTheme.titleMedium),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: Semantics(
                  label: 'Se aplicó al folio $folio',
                  child: const ExcludeSemantics(child: Text('Se aplicó')),
                ),
                selected: member.applied == true,
                onSelected: (selected) => mark(true, selected),
              ),
              ChoiceChip(
                label: Semantics(
                  label: 'Excluir al folio $folio',
                  child: const ExcludeSemantics(child: Text('Excluir')),
                ),
                selected: member.applied == false,
                onSelected: (selected) => mark(false, selected),
              ),
            ],
          ),
          if (member.applied == false) ...[
            const SizedBox(height: 8),
            TextField(
              controller: member.reason,
              minLines: 2,
              maxLines: 2,
              onChanged: (_) {
                if (_exclusionErrors.containsKey(member.animal.id)) {
                  setState(
                    () =>
                        _exclusionErrors = Map.of(_exclusionErrors)
                          ..remove(member.animal.id),
                  );
                }
              },
              decoration: InputDecoration(
                labelText: 'Motivo de la exclusión del folio $folio',
                helperText: 'De 10 a 1,000 caracteres.',
                errorText: _exclusionErrors[member.animal.id],
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _productSection() {
    final products = _products;
    final theme = Theme.of(context);
    final error = _errors[HealthField.product];
    if (products == null || _loadingProducts) {
      return const [LoadingView(label: 'Consultando los productos…')];
    }
    switch (products) {
      case HealthProductsWithheld(:final supportReference):
        return [
          StatusPanel(
            kind: StatusKind.info,
            title: 'Tu cuenta no puede consultar el catálogo de productos.',
            message:
                'Sin el producto no se puede capturar la aplicación. Pide al '
                'dueño del rancho que revise tus permisos de sanidad.',
            supportReference: supportReference,
          ),
        ];
      case HealthProductsFailed(:final message, :final supportReference):
        return [
          StatusPanel(
            kind: StatusKind.error,
            title: message.title,
            message:
                '${message.action} Sin el catálogo no se puede elegir el '
                'producto.',
            supportReference: supportReference,
            actionLabel: 'Reintentar',
            actionIcon: Icons.refresh,
            onAction: _loadProducts,
          ),
        ];
      case HealthProductsLoaded(products: final options, :final hasMore):
        final chosen = _product;
        return [
          TextField(
            controller: _productSearch,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _loadProducts(),
            decoration: const InputDecoration(
              labelText: 'Buscar producto por nombre',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: _loadProducts,
              icon: const Icon(Icons.search),
              label: const Text('Buscar producto'),
            ),
          ),
          const SizedBox(height: 12),
          if (options.isEmpty)
            const StatusPanel(
              kind: StatusKind.empty,
              title: 'No hay productos activos con ese nombre.',
              message:
                  'Los productos los registra el veterinario. Busca con otro '
                  'nombre o pide que lo registre.',
            )
          else
            DropdownButtonFormField<HealthProductOption>(
              // La lista cambia al buscar: se reconstruye el control.
              key: ValueKey(Object.hashAll(options)),
              initialValue: chosen,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Producto aplicado',
                errorText: error,
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
              items: [
                for (final option in options)
                  DropdownMenuItem(
                    value: option,
                    child: Text(
                      '${option.name} (${option.typeLabel})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => setState(() {
                _product = value;
                // Una unidad que el producto nuevo no ofrece deja de estar
                // elegida; nunca se elige otra en su lugar.
                if (!unitOptionsFor(value).contains(_unit)) _unit = null;
                _errors = Map.of(_errors)..remove(HealthField.product);
              }),
            ),
          if (options.isEmpty && error != null) ...[
            const SizedBox(height: 4),
            Text(error, style: TextStyle(color: theme.colorScheme.error)),
          ],
          if (hasMore) ...[
            const SizedBox(height: 4),
            Text(
              'Hay más productos de los que se muestran. Busca por nombre '
              'para encontrar el que necesitas.',
              style: theme.textTheme.bodyMedium,
            ),
          ],
          if (chosen != null) ...[
            const SizedBox(height: 4),
            Text(
              'El producto se registró con la unidad ${chosen.unit}'
              '${chosen.route == null ? '' : ' y la vía ${chosen.route}'}. '
              'La aplicación debe capturarse con esa unidad'
              '${chosen.route == null ? '' : ' y esa vía'}: no se '
              'convierten unidades.',
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ];
    }
  }

  List<Widget> _responsibleSection() {
    final theme = Theme.of(context);
    final applicators = _applicators;
    final people = switch (applicators) {
      ApplicatorsLoaded(:final people) => people,
      _ => const <Applicator>[],
    };
    final self = _self;
    final options = [self, ...people];
    final chosen = _responsible;
    return [
      DropdownButtonFormField<String>(
        key: ValueKey('responsable-${options.length}'),
        initialValue: chosen?.userId,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: '¿Quién aplicó el producto?',
          errorText: _errors[HealthField.responsible],
          errorMaxLines: 3,
          border: const OutlineInputBorder(),
        ),
        items: [
          for (final option in options)
            DropdownMenuItem(
              value: option.userId,
              child: Text(option.label, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (value) => setState(() {
          _responsible = options
              .where((option) => option.userId == value)
              .firstOrNull;
          _errors = Map.of(_errors)..remove(HealthField.responsible);
        }),
      ),
      const SizedBox(height: 4),
      Text(switch (applicators) {
        null => 'Consultando a las otras personas del rancho…',
        ApplicatorsWithheld() =>
          'Tu cuenta no puede consultar a las otras personas del rancho: '
              'por ahora solo puedes indicar una aplicación que hiciste tú.',
        ApplicatorsFailed(:final message) =>
          'No se pudo consultar a las otras personas del rancho. '
              '${message.title}',
        ApplicatorsLoaded(:final unnamed) when unnamed > 0 =>
          unnamed == 1
              ? 'Hay 1 persona del rancho que no se puede mostrar porque '
                    'el servidor no entregó su nombre.'
              : 'Hay $unnamed personas del rancho que no se pueden mostrar '
                    'porque el servidor no entregó su nombre.',
        ApplicatorsLoaded() =>
          'Quien aplicó puede ser distinto de quien transcribe.',
      }, style: theme.textTheme.bodyMedium),
      if (applicators is ApplicatorsFailed)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () {
              setState(() => _applicators = null);
              unawaited(_loadApplicators());
            },
            child: const Text('Consultar de nuevo a las personas'),
          ),
        ),
      const SizedBox(height: 8),
      Text(
        'Transcribe: ${widget.account.name} (tu cuenta).',
        style: theme.textTheme.bodyLarge,
      ),
    ];
  }

  List<Widget> _withdrawalSection() {
    final theme = Theme.of(context);
    if (!_canValidateClinical) {
      return [
        const SectionHeading('Periodo de retiro'),
        const SizedBox(height: 4),
        Text(
          'Lo registra el veterinario. Esta captura se guarda con retiro no '
          'verificado, que no significa cero días.',
          style: theme.textTheme.bodyLarge,
        ),
      ];
    }
    const helper =
        'Déjalo vacío si no se conoce: quedará como no verificado, no como '
        'cero.';
    return [
      const SectionHeading('Periodo de retiro'),
      const SizedBox(height: 12),
      _textField(
        controller: _withdrawalMeat,
        field: HealthField.withdrawalMeat,
        label: 'Retiro para carne (días)',
        helper: helper,
        keyboard: TextInputType.number,
      ),
      const SizedBox(height: 16),
      _textField(
        controller: _withdrawalMilk,
        field: HealthField.withdrawalMilk,
        label: 'Retiro para leche (días)',
        helper: helper,
        keyboard: TextInputType.number,
      ),
    ];
  }
}
