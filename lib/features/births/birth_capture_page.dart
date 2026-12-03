import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../storage/draft_repository.dart';
import '../../session/ranch_day.dart';
import '../../storage/capture_intent_coordinator.dart';
import '../../storage/operation_queue.dart';
import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';
import '../evidence/evidence_source.dart';
import '../evidence/image_processor.dart';
import 'birth_draft.dart';
import 'birth_recovery.dart';
import 'birth_reservation.dart';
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
    this.storage,
    this.reservation,
    this.reservationAccess,
    this.submission,
    this.submissionForDraft,
    this.fixedMother,
    this.onQueued,
    this.evidenceSource,
  }) : assert(reservation == null || reservationAccess != null);

  final BirthScope scope;
  final List<BirthMother> mothers;
  final List<BirthPregnancy> pregnancies;
  final Map<String, String> breeds;
  final Map<String, String> colors;
  final BirthDraftStorage? storage;
  final MotherReservation? reservation;

  /// Live authority supplied by the authenticated host, including local lock.
  final ValueListenable<bool>? reservationAccess;
  final RanchToday? ranchToday;
  final BirthSubmission? submission;
  final BirthSubmission? Function(String draftId)? submissionForDraft;
  final BirthMother? fixedMother;
  final VoidCallback? onQueued;
  final EvidenceSource? evidenceSource;

  @override
  State<BirthCapturePage> createState() => _BirthCapturePageState();
}

class _BirthCapturePageState extends State<BirthCapturePage>
    with WidgetsBindingObserver {
  late var _draft = BirthDraft(
    scope: widget.scope,
    responsibleId: widget.scope.accountId,
    suggestionIsPresumed: widget.fixedMother != null,
  );
  late final BirthScope _originalScope;
  SessionController? _session;
  DialogRoute<bool>? _dialog;
  bool _invalidated = false;
  bool _review = false;
  OffspringDraft? _editing;
  String _quantity = '';
  String? _quantityError;
  String _draftId = BirthDraft.newDraftId();
  late final BirthDraftStorage? _storage;
  late bool _choosing = _storage != null;
  bool _loadingDrafts = false;
  bool _loadedDrafts = false;
  bool _leaving = false;
  bool _writeFailed = false;
  String? _recoveryMessage;
  String? _reviewMessage;
  List<Draft> _saved = [];
  LocalBirthLock? _motherLock;
  LocalBirthLock? _draftLock;
  Future<void> _writes = Future<void>.value();
  Draft? _pendingWrite;
  late final MotherReservation? _reservation = widget.reservation;
  late final ValueListenable<bool>? _reservationAccess =
      widget.reservationAccess;
  bool _foreground = true;
  bool _reservationClosed = false;
  final _photos = <CapturePhoto>[];
  bool _working = false;
  bool _sealed = false;
  bool _submitted = false;
  String? _submissionNotice;
  BirthSubmission? _activeSubmission;

  bool get _canSubmit =>
      widget.submission != null || widget.submissionForDraft != null;

  @override
  void initState() {
    super.initState();
    _originalScope = widget.scope;
    _storage = widget.storage;
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _reservation?.addListener(_reservationChanged);
    _reservationAccess?.addListener(_reservationAccessChanged);
  }

  @override
  void didUpdateWidget(covariant BirthCapturePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scope != _originalScope ||
        widget.storage != _storage ||
        widget.reservation != _reservation ||
        widget.reservationAccess != _reservationAccess) {
      _invalidate();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = SessionScope.of(context);
    if (_session != session) {
      _session?.removeListener(_scopeChanged);
      _session = session..addListener(_scopeChanged);
    }
    if (!_inScope) {
      _invalidate();
    } else if (_choosing && !_loadedDrafts) {
      _loadedDrafts = true;
      unawaited(_loadDrafts());
    }
  }

  bool get _inScope {
    final state = _session?.state;
    return widget.scope == _originalScope &&
        (_storage == null || _storage.accountId == _originalScope.accountId) &&
        state is ActiveSession &&
        state.account.id == _originalScope.accountId &&
        state.activeRanch?.id == _originalScope.ranchId &&
        (state.effectivePermissions.contains('birth.capture') ||
            (!_canSubmit &&
                state.effectivePermissions.contains('reproduction.capture')));
  }

  void _scopeChanged() {
    if (!_inScope && !_invalidated) {
      setState(_invalidate);
    } else if (_isCurrent && _reservation != null) {
      _reserveMother();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _reservationAccessChanged();
  }

  void _reservationChanged() {
    if (!_reservationClosed && _isCurrent) setState(() {});
  }

  void _reservationAccessChanged() {
    if (_reservationClosed) return;
    if (!_foreground || _reservationAccess?.value != true || !_isCurrent) {
      _reservation?.stop(release: false);
      _reservationChanged();
    } else {
      _reserveMother();
    }
  }

  void _reserveMother() {
    final mother = _draft.mother;
    if (_reservationClosed || _reservation == null) return;
    if (mother == null ||
        !_isCurrent ||
        !_foreground ||
        _reservationAccess?.value != true) {
      _reservation.stop(
        release: _isCurrent && _reservationAccess?.value == true,
      );
      _reservationChanged();
    } else {
      final session = _session!;
      final state = session.state;
      final access = _reservationAccess!;
      unawaited(
        _reservation.acquire(
          _originalScope.ranchId,
          mother.id,
          isAuthorized: () =>
              !_invalidated &&
              identical(_session, session) &&
              identical(session.state, state) &&
              access.value,
        ),
      );
    }
  }

  void _invalidate() {
    if (_invalidated) return;
    _invalidated = true;
    _editing = null;
    _review = false;
    _quantity = '';
    _quantityError = null;
    _saved = [];
    _pendingWrite = null;
    _reservation?.stop(release: false);
    _releaseLocks(waitForWrites: true);
    _draft = BirthDraft(
      scope: _originalScope,
      responsibleId: _originalScope.accountId,
      suggestionIsPresumed: widget.fixedMother != null,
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
    _reservationClosed = true;
    WidgetsBinding.instance.removeObserver(this);
    _reservationAccess?.removeListener(_reservationAccessChanged);
    _reservation?.removeListener(_reservationChanged);
    _reservation?.stop(
      release: _isCurrent && _foreground && _reservationAccess?.value == true,
    );
    _session?.removeListener(_scopeChanged);
    _releaseLocks(waitForWrites: true);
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
    if (!mounted || _invalidated || !_inScope || _leaving) return;
    final motherChanged = mother?.id != _draft.mother?.id;
    if (motherChanged) {
      final lock = mother == null
          ? null
          : LocalBirthLock.tryAcquire(_originalScope.ranchId, mother.id);
      if (mother != null && lock == null) {
        setState(
          () => _recoveryMessage =
              'Ya hay una captura abierta para esta madre en este dispositivo.',
        );
        return;
      }
      _motherLock?.release();
      _motherLock = lock;
    }
    setState(() {
      _recoveryMessage = null;
      _draft.changeOrigin(mother, pregnancy);
    });
    if (motherChanged) _reserveMother();
    _changed();
  }

  void _releaseLocks({bool waitForWrites = false}) {
    _motherLock?.release();
    _motherLock = null;
    final draftLock = _draftLock;
    if (draftLock != null) {
      if (waitForWrites) {
        unawaited(_writes.whenComplete(draftLock.release));
      } else {
        draftLock.release();
      }
    }
    _draftLock = null;
  }

  Future<void> _loadDrafts() async {
    _loadingDrafts = true;
    try {
      final drafts = await _storage!.list(_originalScope.ranchId);
      if (!_isCurrent) return;
      setState(() {
        _saved = drafts
            .where(
              (draft) =>
                  draft.ranchId == _originalScope.ranchId &&
                  (widget.fixedMother == null ||
                      draft.payload['mother'] == widget.fixedMother!.id),
            )
            .toList();
        _recoveryMessage = null;
      });
    } catch (_) {
      if (_isCurrent) {
        setState(
          () => _recoveryMessage = 'No se pudieron consultar los borradores.',
        );
      }
    } finally {
      if (_isCurrent) setState(() => _loadingDrafts = false);
    }
  }

  bool get _isCurrent => mounted && !_invalidated && _inScope;

  Future<void> _continue(Draft saved) async {
    if (!_isCurrent || !_choosing || _loadingDrafts) return;
    final lock = LocalBirthLock.tryAcquire(
      _originalScope.ranchId,
      saved.draftId,
      draft: true,
    );
    if (lock == null) {
      setState(() => _recoveryMessage = 'Este borrador ya está abierto.');
      return;
    }
    setState(() => _loadingDrafts = true);
    try {
      final latest = (await _storage!.list(_originalScope.ranchId))
          .where(
            (item) =>
                item.ranchId == _originalScope.ranchId &&
                item.draftId == saved.draftId,
          )
          .firstOrNull;
      if (!_isCurrent) {
        lock.release();
        return;
      }
      if (latest == null) {
        lock.release();
        await _loadDrafts();
        return;
      }
      final restored = BirthDraft.restore(
        scope: _originalScope,
        data: latest.payload,
        mothers: widget.mothers,
        pregnancies: widget.pregnancies,
        suggestionIsPresumed: widget.fixedMother != null,
      );
      final quantity = latest.payload['quantityInput'] as String? ?? '';
      if (restored.offspring.any(
        (child) =>
            child.breed != null && !widget.breeds.containsKey(child.breed) ||
            child.color != null && !widget.colors.containsKey(child.color),
      )) {
        throw const FormatException('Catálogo de borrador no disponible');
      }
      final mother = restored.mother;
      final motherLock = mother == null
          ? null
          : LocalBirthLock.tryAcquire(_originalScope.ranchId, mother.id);
      if (mother != null && motherLock == null) {
        lock.release();
        setState(
          () => _recoveryMessage =
              'Ya hay una captura abierta para esta madre en este dispositivo.',
        );
        return;
      }
      setState(() {
        _draftLock = lock;
        _motherLock = motherLock;
        _draftId = saved.draftId;
        _draft = restored;
        _quantity = quantity;
        _choosing = false;
        _recoveryMessage = null;
      });
      _reserveMother();
    } catch (_) {
      lock.release();
      if (_isCurrent) {
        setState(
          () => _recoveryMessage =
              'No se pudo continuar el borrador con los datos vigentes.',
        );
      }
    } finally {
      if (_isCurrent) setState(() => _loadingDrafts = false);
    }
  }

  Future<void> _discard(Draft saved) async {
    if (!await _ask(
          'Descartar borrador',
          'Se eliminará este borrador local.',
        ) ||
        !_isCurrent ||
        _loadingDrafts) {
      return;
    }
    final lock = LocalBirthLock.tryAcquire(
      _originalScope.ranchId,
      saved.draftId,
      draft: true,
    );
    if (lock == null) {
      setState(
        () => _recoveryMessage = 'Cierra este borrador antes de descartarlo.',
      );
      return;
    }
    setState(() => _loadingDrafts = true);
    try {
      await _storage!.discard(_originalScope.ranchId, saved.draftId);
      if (_isCurrent) await _loadDrafts();
    } catch (_) {
      if (_isCurrent) {
        setState(() => _recoveryMessage = 'No se pudo descartar el borrador.');
      }
    } finally {
      lock.release();
      if (_isCurrent) setState(() => _loadingDrafts = false);
    }
  }

  void _changed() {
    final storage = _storage;
    if (!_isCurrent || storage == null || _choosing) return;
    _draftLock ??= LocalBirthLock.tryAcquire(
      _originalScope.ranchId,
      _draftId,
      draft: true,
    );
    if (_draftLock == null) {
      setState(() => _writeFailed = true);
      return;
    }
    if (_pendingWrite != null) {
      _pendingWrite = birthDraftRecord(_draftId, _draft, _quantity);
      return;
    }
    _pendingWrite = birthDraftRecord(_draftId, _draft, _quantity);
    _writes = _writes.then((_) async {
      while (_isCurrent && _pendingWrite != null) {
        final pending = _pendingWrite!;
        _pendingWrite = null;
        var failed = false;
        try {
          await storage.save(pending);
        } catch (_) {
          failed = true;
        }
        if (_isCurrent && failed != _writeFailed) {
          setState(() => _writeFailed = failed);
        }
      }
    });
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
    if (_working || _leaving) return;
    if (_editing != null) {
      setState(() => _editing = null);
      return;
    }
    if (_isCurrent &&
        _storage != null &&
        !_submitted &&
        !_sealed &&
        !_choosing &&
        _hasCapture) {
      FocusScope.of(context).unfocus();
      setState(() => _leaving = true);
      _changed();
      await _writes;
      if (!mounted) return;
      setState(() => _leaving = false);
      if (_isCurrent && _writeFailed) return;
    }
    if (_storage == null &&
        !_invalidated &&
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
      _reservationClosed = true;
      _reservation?.stop(
        release: _isCurrent && _reservationAccess?.value == true,
      );
      _releaseLocks();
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
    final submission = _activeSubmission ??=
        widget.submission ?? widget.submissionForDraft?.call(_draftId);
    if (submission == null ||
        _working ||
        !_inScope ||
        _reservation?.status == MotherReservationStatus.conflict) {
      return;
    }
    setState(() => _working = true);
    try {
      final today = widget.ranchToday?.call(_originalScope.ranchId);
      _draft.capturePayload(today);
      await _writes;
      if (!_isCurrent) return;
      _sealed = true;
      final result = await submission.confirm(_draft, today, _photos);
      if (!mounted || _invalidated || !_inScope) return;
      if (result.status == CaptureConfirmationStatus.confirmed) {
        _submitted = true;
        _reservationClosed = true;
        unawaited(_reservation?.stop(release: true));
        _photos.clear();
        _submissionNotice =
            'Parto guardado en tu teléfono. Consulta su resultado en Pendientes.';
        widget.onQueued?.call();
        try {
          await _storage?.discard(_originalScope.ranchId, _draftId);
        } on Exception {
          // La intención promovida conserva el vínculo con el envío.
        }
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
    if (_quantityError == null) _changed();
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
            !_canSubmit && _storage == null
                ? 'Registrar parto · Demostración'
                : 'Registrar parto',
          ),
          leading: ModalRoute.of(context)?.canPop == true
              ? BackButton(onPressed: _back)
              : null,
        ),
        bottomNavigationBar: _captureFooter(),
        body: _invalidated
            ? const Center(
                child: Text('El contexto cambió. Abre un borrador nuevo.'),
              )
            : _choosing
            ? _recoveryPanel()
            : AbsorbPointer(
                absorbing: _leaving,
                child: ListView(
                  key: ValueKey((
                    _originalScope,
                    _editing?.clientRef ?? (_review ? 'review' : 'birth'),
                  )),
                  padding: const EdgeInsets.all(16),
                  children: [
                    SectionHeading(
                      _editing != null
                          ? 'Datos de la cría'
                          : _review
                          ? 'Revisar el parto'
                          : 'Datos del parto',
                      large: true,
                    ),
                    const SizedBox(height: 8),
                    if (!_canSubmit && _storage == null)
                      const Text(
                        'Datos de ejemplo. La captura permanece en esta pantalla.',
                      ),
                    if (_storage != null && !_submitted)
                      const Text(
                        'Borrador en tu teléfono. Al confirmarlo quedará pendiente de envío.',
                      ),
                    if (_motherLock != null &&
                        _reservation?.status != MotherReservationStatus.held)
                      const Text(
                        'La madre está apartada en este teléfono. Puede quedar libre en otros dispositivos.',
                      ),
                    if (_motherLock != null && _reservation != null)
                      ..._reservationNotice(),
                    if (_recoveryMessage case final message?) _error(message),
                    if (_reviewMessage case final message?) _error(message),
                    if (_writeFailed)
                      _error(
                        'No se pudo guardar el borrador. Salir volverá a intentarlo.',
                      ),
                    const SizedBox(height: 16),
                    if (_editing case final child?) ...[
                      Text('Ficha ${_draft.offspring.indexOf(child) + 1}'),
                      OffspringForm(
                        draft: _draft,
                        child: child,
                        breeds: widget.breeds,
                        colors: widget.colors,
                        onChanged: _changed,
                      ),
                    ] else ...[
                      if (_review) ..._summary() else ..._capture(),
                      if (!_sealed && !_working) ..._fiches(validation),
                      if (_review && _canSubmit) ...[
                        if (widget.evidenceSource != null && !_sealed)
                          OutlinedButton(
                            onPressed: _working || _photos.length >= 20
                                ? null
                                : _addPhoto,
                            child: Text('Adjuntar foto (${_photos.length}/20)'),
                          ),
                        if (_submissionNotice != null) Text(_submissionNotice!),
                      ],
                      if (_review && !_sealed && !_working)
                        OutlinedButton(
                          onPressed: () => setState(() => _review = false),
                          child: const Text('Volver a editar'),
                        ),
                    ],
                    if (_storage != null && _editing == null)
                      TextButton(onPressed: _back, child: const Text('Salir')),
                  ],
                ),
              ),
      ),
    );
  }

  Widget? _captureFooter() {
    if (_invalidated || _choosing) return null;
    final Widget action;
    if (_editing != null) {
      action = FilledButton(
        onPressed: _leaving ? null : () => setState(() => _editing = null),
        child: const Text('Volver al parto'),
      );
    } else if (!_review) {
      action = FilledButton(
        onPressed: _leaving ? null : _openReview,
        child: const Text('Revisar parto'),
      );
    } else if (_canSubmit && !_submitted) {
      action = FilledButton(
        onPressed:
            _leaving ||
                _working ||
                _reservation?.status == MotherReservationStatus.conflict
            ? null
            : _confirmCapture,
        child: Text(_sealed ? 'Verificar guardado' : 'Guardar en el teléfono'),
      );
    } else {
      return null;
    }
    return FieldActionBar(child: action);
  }

  void _openReview() {
    if (!_isCurrent) return;
    final available = hasValidRanchDay(
      widget.ranchToday?.call(_originalScope.ranchId),
    );
    setState(() {
      _reviewMessage = available ? null : missingRanchDayMessage;
      _review = available;
    });
  }

  List<Widget> _reservationNotice() {
    final status = _reservation!.status;
    return [
      Text(switch (status) {
        MotherReservationStatus.held => 'La madre está apartada para este parto.',
        MotherReservationStatus.checking => 'Comprobando la reserva…',
        MotherReservationStatus.conflict =>
          'Otra captura tiene una reserva vigente. Revisa antes de continuar.',
        MotherReservationStatus.revalidating =>
          'Comprobando si la madre sigue apartada…',
        MotherReservationStatus.expired =>
          'La reserva venció. Vuelve a comprobarla.',
        MotherReservationStatus.offline =>
          'No se pudo comprobar la reserva. Intenta al recuperar señal.',
        _ => 'Todavía no se comprobó la reserva.',
      }),
      if (_reservationAccess?.value == true &&
          status != MotherReservationStatus.held &&
          status != MotherReservationStatus.checking &&
          status != MotherReservationStatus.revalidating)
        TextButton(
          onPressed: _reserveMother,
          child: const Text('Comprobar reserva'),
        ),
    ];
  }

  Widget _recoveryPanel() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text(
        'Borradores de parto',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      if (_loadingDrafts) const LinearProgressIndicator(),
      if (_recoveryMessage case final message?) ...[
        _error(message),
        TextButton(
          onPressed: _loadingDrafts
              ? null
              : () => setState(() => unawaited(_loadDrafts())),
          child: const Text('Actualizar borradores'),
        ),
      ],
      for (final draft in _saved) ...[
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(_draftLabel(draft)),
          subtitle: Wrap(
            children: [
              TextButton(
                onPressed: _loadingDrafts ? null : () => _continue(draft),
                child: const Text('Continuar borrador'),
              ),
              TextButton(
                onPressed: _loadingDrafts ? null : () => _discard(draft),
                child: const Text('Descartar'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
      ],
      FilledButton(
        onPressed: _loadingDrafts || _recoveryMessage != null && _saved.isEmpty
            ? null
            : () {
                setState(() {
                  _choosing = false;
                  _recoveryMessage = null;
                });
                if (widget.fixedMother case final mother?) {
                  unawaited(_changeOrigin(mother, null));
                }
              },
        child: const Text('Nuevo borrador'),
      ),
    ],
  );

  String _draftLabel(Draft draft) {
    final mother = widget.mothers
        .where(
          (item) =>
              item.scope == _originalScope &&
              item.id == draft.payload['mother'],
        )
        .firstOrNull;
    final date = draft.payload['date'];
    return '${mother?.label ?? 'Madre sin seleccionar'} · ${date is String && date.trim().isNotEmpty ? date : 'Fecha pendiente'}';
  }

  List<Widget> _capture() {
    final mothers = widget.mothers.where(
      (mother) => mother.scope == widget.scope,
    );
    final pregnancies = widget.pregnancies.where(
      (item) => BirthDraft.allowsPregnancy(_draft.mother, item),
    );
    return [
      if (widget.fixedMother case final mother?)
        Text('Madre: ${mother.label}')
      else
        DropdownButtonFormField<BirthMother>(
          key: ValueKey((_draft.mother, _originRevision, 'mother')),
          initialValue: _draft.mother,
          isExpanded: true,
          itemHeight: null,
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
          isExpanded: true,
          itemHeight: null,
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
        'Fecha del parto (AAAA-MM-DD)',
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
        'Número de crías',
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
          onChanged: (value) {
            setState(() => _draft.extraConfirmed = value!);
            _changed();
          },
        ),
        _input(
          'Motivo de la cantidad extraordinaria',
          _draft.extraReason,
          (value) => _draft.extraReason = value,
        ),
      ],
      if (_quantityError case final error?) _error(error),
      OutlinedButton(onPressed: _grow, child: const Text('Preparar fichas')),
    ];
  }

  int _originRevision = 0;

  List<Widget> _summary() {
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
    ];
  }

  List<Widget> _fiches(Map<String, List<String>> validation) => [
    const SizedBox(height: 16),
    const SectionHeading('Crías'),
    const SizedBox(height: 8),
    Text(
      'Total: ${_draft.total} · Vivas: ${_draft.live} · Sin vida: ${_draft.stillborn}',
    ),
    for (final (index, child) in _draft.offspring.indexed)
      DecoratedBox(
        key: ValueKey(child.clientRef),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Ficha ${index + 1}${child.trimmedFolio.isEmpty ? '' : ' · ${child.trimmedFolio}'}',
              ),
              if (_review) ...[
                Text(switch (child.condition) {
                  BirthCondition.live => 'Viva',
                  BirthCondition.stillborn => 'Nació sin vida',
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
                        _changed();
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
  }) => Padding(
    key: revision == null ? ValueKey(label) : ValueKey((label, revision)),
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      initialValue: initial,
      decoration: InputDecoration(labelText: label, hintText: hint),
      keyboardType: number ? TextInputType.number : null,
      onChanged: (value) {
        changed(value);
        _changed();
      },
    ),
  );
}
