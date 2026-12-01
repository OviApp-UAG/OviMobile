import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../session/ranch_day.dart';
import '../../storage/capture_intent_coordinator.dart';
import '../../storage/operation_queue.dart';
import '../evidence/evidence_source.dart';
import '../evidence/image_processor.dart';
import 'birth_draft.dart';
import 'birth_submission.dart';
import 'offspring_form.dart';

/// Inputs supplied by the development composition. MOB-010/API-022 will supply
/// authorized animal, catalog and pregnancy data at the production entry point.
class BirthCapturePage extends StatefulWidget {
  const BirthCapturePage({
    super.key,
    required this.scope,
    required this.mothers,
    required this.pregnancies,
    required this.breeds,
    required this.colors,
    this.ranchToday,
    this.submission,
    this.evidenceSource,
  });

  final BirthScope scope;
  final List<BirthMother> mothers;
  final List<BirthPregnancy> pregnancies;
  final Map<String, String> breeds;
  final Map<String, String> colors;
  final RanchToday? ranchToday;
  final BirthSubmission? submission;
  final EvidenceSource? evidenceSource;

  @override
  State<BirthCapturePage> createState() => _BirthCapturePageState();
}

class _BirthCapturePageState extends State<BirthCapturePage> {
  late var _draft = BirthDraft(
    scope: widget.scope,
    responsibleId: widget.scope.accountId,
  );
  late final BirthScope _originalScope;
  SessionController? _session;
  DialogRoute<bool>? _dialog;
  bool _invalidated = false;
  bool _review = false;
  OffspringDraft? _editing;
  String _quantity = '';
  String? _quantityError;
  final _photos = <CapturePhoto>[];
  bool _working = false;
  bool _sealed = false;
  bool _submitted = false;
  String? _submissionNotice;

  @override
  void initState() {
    super.initState();
    _originalScope = widget.scope;
  }

  @override
  void didUpdateWidget(covariant BirthCapturePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scope != _originalScope) _invalidate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = SessionScope.of(context);
    if (_session != session) {
      _session?.removeListener(_scopeChanged);
      _session = session..addListener(_scopeChanged);
    }
    if (!_inScope) _invalidate();
  }

  bool get _inScope {
    final state = _session?.state;
    return widget.scope == _originalScope &&
        state is ActiveSession &&
        state.account.id == _originalScope.accountId &&
        state.activeRanch?.id == _originalScope.ranchId &&
        state.effectivePermissions.contains(
          widget.submission == null ? 'reproduction.capture' : 'birth.capture',
        );
  }

  void _scopeChanged() {
    if (!_inScope && !_invalidated) setState(_invalidate);
  }

  void _invalidate() {
    if (_invalidated) return;
    _invalidated = true;
    _editing = null;
    _review = false;
    _quantity = '';
    _quantityError = null;
    _draft = BirthDraft(
      scope: _originalScope,
      responsibleId: _originalScope.accountId,
    );
    _dismissDialog();
    _photos.clear();
    _submissionNotice = null;
  }

  void _dismissDialog() {
    final dialog = _dialog;
    if (dialog != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (dialog.isActive) dialog.navigator?.removeRoute(dialog, false);
      });
    }
  }

  @override
  void dispose() {
    _session?.removeListener(_scopeChanged);
    _dismissDialog();
    super.dispose();
  }

  Future<void> _changeOrigin(
    BirthMother? mother,
    BirthPregnancy? pregnancy,
  ) async {
    if ((_draft.total != 0 ||
            _draft.historicalReason.trim().isNotEmpty ||
            _draft.noPregnancyReason.trim().isNotEmpty) &&
        !await _ask(
          'Cambiar origen del parto',
          'Se volverá a establecer la filiación y se descartarán las '
              'justificaciones históricas anteriores. Los demás datos de las '
              'crías se conservan.',
        )) {
      return;
    }
    if (!mounted || _invalidated) return;
    setState(() => _draft.changeOrigin(mother, pregnancy));
  }

  Future<bool> _ask(String title, String detail) async {
    if (_dialog != null || _invalidated || !_inScope) return false;
    final route = DialogRoute<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    _dialog = route;
    try {
      final confirmed = await Navigator.of(
        context,
        rootNavigator: true,
      ).push(route);
      return confirmed == true && mounted && !_invalidated && _inScope;
    } finally {
      if (identical(_dialog, route)) _dialog = null;
    }
  }

  bool get _hasCapture =>
      _draft.total != 0 ||
      _draft.mother != null ||
      [
        _draft.date,
        _draft.time,
        _draft.historicalReason,
        _draft.noPregnancyReason,
        _draft.extraReason,
        _quantity,
      ].any((value) => value.trim().isNotEmpty) ||
      _draft.extraConfirmed;

  Future<void> _back() async {
    if (_working) return;
    if (_editing != null) {
      setState(() => _editing = null);
      return;
    }
    if (!_invalidated &&
        !_submitted &&
        !_sealed &&
        _hasCapture &&
        !await _ask(
          'Descartar borrador',
          'Los datos capturados se perderán al salir de la demostración.',
        )) {
      return;
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _addPhoto() async {
    final source = widget.evidenceSource;
    final mother = _draft.mother;
    if (source == null ||
        mother == null ||
        _photos.length >= 20 ||
        _working ||
        _sealed) {
      return;
    }
    setState(() => _working = true);
    try {
      final bytes = await source.select((
        accountId: _originalScope.accountId,
        ranchId: _originalScope.ranchId,
        resourceId: mother.id,
      ));
      if (bytes == null || !mounted || !_inScope) return;
      final image = await const FlutterEvidenceImageProcessor().process(bytes);
      if (mounted && !_invalidated && _inScope) {
        _photos.add(CapturePhoto(image));
      }
    } catch (_) {
      if (mounted && _inScope) {
        _submissionNotice = 'No se pudo preparar la foto.';
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _confirmCapture() async {
    final submission = widget.submission;
    if (submission == null || _working || !_inScope) return;
    setState(() => _working = true);
    try {
      final today = widget.ranchToday?.call(_originalScope.ranchId);
      _draft.capturePayload(today);
      _sealed = true;
      final result = await submission.confirm(_draft, today, _photos);
      if (!mounted || _invalidated || !_inScope) return;
      if (result.status == CaptureConfirmationStatus.confirmed ||
          result.status ==
              CaptureConfirmationStatus.committedVerificationUnavailable) {
        _submitted = true;
        _photos.clear();
        _submissionNotice = 'Parto guardado en el dispositivo.';
      } else {
        _submissionNotice = 'No se pudo verificar el guardado. Puedes consultar de nuevo la misma captura.';
      }
    } on FormatException catch (error) {
      _submissionNotice = error.message;
    } catch (_) {
      _submissionNotice =
          'No se pudo confirmar el guardado en este dispositivo.';
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _grow() {
    final count = int.tryParse(_quantity.trim());
    setState(() {
      _quantityError = null;
      if (count == null || count < 1) {
        _quantityError = 'Indica una cantidad entera mayor que cero.';
      } else if (count > BirthDraft.previewLimit) {
        _quantityError = BirthDraft.previewLimitMessage;
      } else if (count < _draft.total) {
        _quantityError = 'Para reducir el total, cancela las fichas concretas.';
      } else if (count > 10 &&
          (!_draft.extraConfirmed ||
              !BirthDraft.validReason(_draft.extraReason))) {
        _quantityError =
            'Confirma la cantidad extraordinaria y escribe el motivo.';
      } else {
        _draft.growTo(count);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final validation = _review
        ? _draft.validateOffspring()
        : const <String, List<String>>{};
    return PopScope<void>(
      canPop: _invalidated,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.submission == null
                ? 'Registrar parto · Demostración'
                : 'Registrar parto',
          ),
          leading: ModalRoute.of(context)?.canPop == true
              ? BackButton(onPressed: _back)
              : null,
        ),
        body: _invalidated
            ? const Center(
                child: Text('El contexto cambió. Abre un borrador nuevo.'),
              )
            : ListView(
                key: ValueKey((
                  _originalScope,
                  _editing?.clientRef ?? (_review ? 'review' : 'birth'),
                )),
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    _review ? 'Vista previa' : 'Borrador local',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  if (widget.submission == null)
                    const Text(
                      'Datos de ejemplo. La captura permanece en esta pantalla.',
                    ),
                  const SizedBox(height: 16),
                  if (_editing case final child?) ...[
                    Text('Ficha ${_draft.offspring.indexOf(child) + 1}'),
                    OffspringForm(
                      draft: _draft,
                      child: child,
                      breeds: widget.breeds,
                      colors: widget.colors,
                    ),
                    OutlinedButton(
                      onPressed: () => setState(() => _editing = null),
                      child: const Text('Volver al parto'),
                    ),
                  ] else ...[
                    if (_review) ..._summary(validation) else ..._capture(),
                    if (!_sealed && !_working) ..._fiches(validation),
                    if (_review && widget.submission != null) ...[
                      if (widget.evidenceSource != null && !_sealed)
                        OutlinedButton(
                          onPressed: _working || _photos.length >= 20
                              ? null
                              : _addPhoto,
                          child: Text('Adjuntar foto (${_photos.length}/20)'),
                        ),
                      if (!_submitted)
                        FilledButton(
                          onPressed: _working ? null : _confirmCapture,
                          child: Text(
                            _sealed
                                ? 'Verificar guardado'
                                : 'Confirmar en el dispositivo',
                          ),
                        ),
                      if (_submissionNotice != null) Text(_submissionNotice!),
                    ],
                    if (_review && !_sealed && !_working)
                      OutlinedButton(
                        onPressed: () => setState(() => _review = false),
                        child: const Text('Volver a editar'),
                      )
                    else if (!_review)
                      FilledButton(
                        onPressed: () => setState(() => _review = true),
                        child: const Text('Revisar borrador'),
                      ),
                  ],
                ],
              ),
      ),
    );
  }

  List<Widget> _capture() {
    final mothers = widget.mothers.where(
      (mother) => mother.scope == widget.scope,
    );
    final pregnancies = widget.pregnancies.where(
      (item) => BirthDraft.allowsPregnancy(_draft.mother, item),
    );
    return [
      DropdownButtonFormField<BirthMother>(
        key: ValueKey((_draft.mother, _originRevision, 'mother')),
        initialValue: _draft.mother,
        decoration: const InputDecoration(labelText: 'Madre'),
        items: [
          for (final mother in mothers)
            DropdownMenuItem(value: mother, child: Text(mother.label)),
        ],
        onChanged: (mother) async {
          if (mother != _draft.mother) await _changeOrigin(mother, null);
          if (mounted) setState(() => _originRevision++);
        },
      ),
      if (_draft.mother != null)
        DropdownButtonFormField<String>(
          key: ValueKey((_draft.mother, _originRevision)),
          initialValue: _draft.pregnancy?.id ?? '',
          decoration: const InputDecoration(labelText: 'Gestación'),
          items: [
            const DropdownMenuItem(
              value: '',
              child: Text('Sin gestación documentada'),
            ),
            for (final pregnancy in pregnancies)
              DropdownMenuItem(
                value: pregnancy.id,
                child: Text(pregnancy.label),
              ),
          ],
          onChanged: (id) async {
            final pregnancy = pregnancies
                .where((item) => item.id == id)
                .firstOrNull;
            if (pregnancy != _draft.pregnancy) {
              await _changeOrigin(_draft.mother, pregnancy);
            }
            if (mounted) setState(() => _originRevision++);
          },
        ),
      if (_draft.mother != null && _draft.pregnancy == null) ...[
        _input(
          'Motivo del registro histórico',
          _draft.historicalReason,
          (value) => _draft.historicalReason = value,
          revision: _originRevision,
        ),
        _input(
          'Motivo de ausencia de gestación',
          _draft.noPregnancyReason,
          (value) => _draft.noPregnancyReason = value,
          revision: _originRevision,
        ),
      ],
      if (_draft.pregnancy case final pregnancy?) Text(_father(pregnancy)),
      _input(
        'Fecha efectiva (AAAA-MM-DD)',
        _draft.date,
        (value) => _draft.date = value,
      ),
      _input(
        'Hora conocida con zona (opcional)',
        _draft.time,
        (value) => _draft.time = value,
        hint: '08:30:00-06:00',
      ),
      _input(
        'Cantidad para generar fichas',
        _quantity,
        (value) => setState(() {
          _quantity = value;
          _quantityError = null;
        }),
        number: true,
      ),
      if ((int.tryParse(_quantity.trim()) ?? 0) > 10 || _draft.total > 10) ...[
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Confirmo una cantidad mayor de diez'),
          value: _draft.extraConfirmed,
          onChanged: (value) => setState(() => _draft.extraConfirmed = value!),
        ),
        _input(
          'Motivo de la cantidad extraordinaria',
          _draft.extraReason,
          (value) => _draft.extraReason = value,
        ),
      ],
      if (_quantityError case final error?) _error(error),
      OutlinedButton(onPressed: _grow, child: const Text('Generar fichas')),
    ];
  }

  int _originRevision = 0;

  List<Widget> _summary(Map<String, List<String>> validation) {
    final errors = _draft.errors(
      ranchToday: widget.ranchToday?.call(_originalScope.ranchId),
    );
    return [
      Text('Madre: ${_draft.mother?.label ?? 'Sin seleccionar'}'),
      Text('Fecha: ${_draft.date.trim()}'),
      Text(
        'Hora: ${_draft.time.trim().isEmpty ? 'Desconocida' : _draft.time.trim()}',
      ),
      Text(
        'Gestación: ${_draft.pregnancy?.label ?? 'Sin gestación documentada'}',
      ),
      if (_draft.pregnancy case final pregnancy?) Text(_father(pregnancy)),
      for (final error in errors) _error(error),
      if (errors.isEmpty && validation.values.every((errors) => errors.isEmpty))
        const Text('Sin errores de validación local'),
    ];
  }

  List<Widget> _fiches(Map<String, List<String>> validation) => [
    Text(
      'Total: ${_draft.total} · Vivas: ${_draft.live} · Mortinatas: ${_draft.stillborn}',
    ),
    for (final (index, child) in _draft.offspring.indexed)
      Card(
        key: ValueKey(child.clientRef),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Ficha ${index + 1}${child.trimmedFolio.isEmpty ? '' : ' · ${child.trimmedFolio}'}',
              ),
              if (_review) ...[
                Text(switch (child.condition) {
                  BirthCondition.live => 'Viva',
                  BirthCondition.stillborn => 'Mortinata',
                  null => 'Condición sin seleccionar',
                }),
                Text(
                  'Sexo: ${switch (child.sex) {
                    OffspringSex.male => 'Macho',
                    OffspringSex.female => 'Hembra',
                    OffspringSex.undetermined => 'Indeterminado',
                    null => 'Sin seleccionar',
                  }} · Raza: ${widget.breeds[child.breed] ?? 'Sin seleccionar'} · '
                  'Color: ${widget.colors[child.color] ?? 'Sin seleccionar'}',
                ),
                Text(
                  'Peso: ${child.weight.trim().isEmpty ? 'Pendiente' : '${child.weight.trim()} kg'}',
                ),
                Text(switch (child.paternity) {
                  PaternityType.internal => 'Padre de la gestación',
                  PaternityType.presumed => 'Filiación presunta',
                  PaternityType.unknown =>
                    'Filiación desconocida: ${child.unknownReason.trim()}',
                }),
                Text('Faltantes: ${child.missing.join(', ')}'),
                for (final error in validation[child.clientRef]!) _error(error),
              ],
              Wrap(
                children: [
                  TextButton(
                    onPressed: () => setState(() => _editing = child),
                    child: Text('Editar ficha ${index + 1}'),
                  ),
                  TextButton(
                    onPressed: () async {
                      final confirmed = await _ask(
                        'Cancelar ficha ${index + 1}',
                        'Se retirará esta ficha y se reducirá el total.',
                      );
                      if (confirmed && mounted && !_invalidated) {
                        setState(() => _draft.cancel(child.clientRef));
                      }
                    },
                    child: Text('Cancelar ficha ${index + 1}'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
  ];

  Widget _error(String message) => Text(
    message,
    style: TextStyle(color: Theme.of(context).colorScheme.error),
  );

  static String _father(BirthPregnancy pregnancy) =>
      'Padre sugerido: ${pregnancy.fatherLabel ?? 'Sin referencia'} · '
      'Certeza de la sugerencia de origen: ${pregnancy.certainty?.label ?? 'Sin información'}';

  Widget _input(
    String label,
    String initial,
    ValueChanged<String> changed, {
    String? hint,
    bool number = false,
    int? revision,
  }) => TextFormField(
    key: revision == null ? ValueKey(label) : ValueKey((label, revision)),
    initialValue: initial,
    decoration: InputDecoration(labelText: label, hintText: hint),
    keyboardType: number ? TextInputType.number : null,
    onChanged: changed,
  );
}
