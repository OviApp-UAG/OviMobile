import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../api/user_messages.dart';
import '../../ui/status_views.dart';
import 'animal_catalogs.dart';
import 'animal_display.dart';
import 'animal_draft.dart';
import 'animal_fields.dart';
import 'animal_models.dart';
import 'animal_service.dart';
import 'pending_animal_registrations.dart';

/// Título del aviso cuando no se sabe si el animal se registró.
const String animalOutcomeUnknownTitle = 'No sabemos si el animal se registró.';

/// Título del aviso cuando el servidor no procesó un alta (401 o 429) que
/// nunca estuvo en duda.
const String animalNotProcessedTitle = 'El envío del animal no se procesó.';

/// Etiqueta del botón que cierra el formulario tras `409
/// IDEMPOTENCY_CONFLICT`.
const String animalBackToListLabel = 'Volver a la lista';

/// Etiqueta del botón que reenvía el alta en duda.
const String animalRetrySubmitLabel = 'Reintentar el envío';

/// Etiqueta del botón principal del formulario.
const String registerAnimalLabel = 'Registrar animal';

/// Formulario «Registrar animal» para compra, donación o regularización
/// (`POST R/animals/`, RF-05, REGLAS 5.1, ADR-005).
///
/// - Exige los mínimos del contrato y permite declarar faltantes con motivo,
///   sin datos inventados. Nada viene preseleccionado.
/// - El envío lo registra [registrations] antes de salir. Si su resultado no
///   se conoce, el formulario queda en solo lectura con una única acción:
///   reintentar el mismo envío.
/// - Con [operationId] abre directamente un alta en duda.
///
/// Al conocerse que el animal quedó registrado o en revisión, cierra la
/// página devolviendo el resultado.
class RegisterAnimalPage extends StatefulWidget {
  const RegisterAnimalPage({
    super.key,
    required this.service,
    required this.registrations,
    required this.accountId,
    required this.accountName,
    required this.ranchId,
    required this.ranchName,
    this.operationId,
    this.today,
  });

  final AnimalService service;
  final PendingAnimalRegistrations registrations;
  final String accountId;
  final String accountName;
  final String ranchId;
  final String ranchName;

  /// Alta en duda que se abre en solo lectura para reintentarla.
  final String? operationId;

  /// Fecha de hoy para rechazar fechas futuras; por omisión, la del
  /// dispositivo.
  final DateTime Function()? today;

  @override
  State<RegisterAnimalPage> createState() => _RegisterAnimalPageState();
}

final class _Notice {
  const _Notice({
    required this.kind,
    required this.title,
    required this.message,
    this.supportReference,
  });

  final StatusKind kind;
  final String title;
  final String message;
  final String? supportReference;
}

/// Estado de captura de un progenitor.
final class _ParentState {
  ParentChoice? choice;
  final folio = TextEditingController();
  final reason = TextEditingController();
  ParentMatch? match;
  ParentCertainty? certainty;
  bool searching = false;
  String? searchMessage;

  ParentInput toInput() => ParentInput(
    choice: choice,
    folio: folio.text,
    match: match,
    certainty: certainty,
    reason: reason.text,
  );

  void load(ParentInput input) {
    choice = input.choice;
    folio.text = input.folio;
    reason.text = input.reason;
    match = input.match;
    certainty = input.certainty;
    searchMessage = null;
  }

  void dispose() {
    folio.dispose();
    reason.dispose();
  }
}

class _RegisterAnimalPageState extends State<RegisterAnimalPage> {
  final _scroll = ScrollController();

  final _folio = TextEditingController();
  final _sexReason = TextEditingController();
  final _entryDate = TextEditingController();
  final _birthDate = TextEditingController();
  final _ageYears = TextEditingController();
  final _ageMonths = TextEditingController();
  final _estimationDate = TextEditingController();
  final _birthReason = TextEditingController();
  final _weight = TextEditingController();
  final _weightDate = TextEditingController();
  final _weightReason = TextEditingController();
  final _mother = _ParentState();
  final _father = _ParentState();

  AnimalSex? _sex;
  String? _breed;
  String? _color;
  EntryReason? _entryReason;
  BirthInfoKind? _birthKind;
  WeightInfoKind? _weightKind;
  bool _ownerConfirmed = false;

  /// Cambia para reconstruir las listas con otro valor inicial (al volver a
  /// cargar un borrador rechazado).
  int _formGeneration = 0;

  final Map<AnimalFormField, GlobalKey> _fieldKeys = {
    for (final field in AnimalFormField.values) field: GlobalKey(),
  };
  final Map<AnimalFormField, FocusNode> _focus = {
    for (final field in AnimalFormField.values) field: FocusNode(),
  };

  AnimalCatalog? _breeds;
  AnimalCatalog? _colors;
  AnimalCatalogFailed? _catalogFailure;
  bool _catalogsLoading = false;

  bool _submitting = false;
  Map<AnimalFormField, String> _errors = const {};
  _Notice? _notice;

  /// Alta conservada que muestra esta pantalla, o `null` si se captura una
  /// nueva.
  String? _operationId;

  /// Contenido enviado que recibió `409 IDEMPOTENCY_CONFLICT`. Ya no se
  /// puede enviar: solo cabe volver a la lista y revisar (ADR-005).
  AnimalRegistrationDraft? _conflictDraft;
  AnimalRegistrationConflict? _conflict;

  List<TextEditingController> get _textControllers => [
    _folio,
    _sexReason,
    _entryDate,
    _birthDate,
    _ageYears,
    _ageMonths,
    _estimationDate,
    _birthReason,
    _weight,
    _weightDate,
    _weightReason,
    _mother.folio,
    _mother.reason,
    _father.folio,
    _father.reason,
  ];

  CalendarDate get _today =>
      CalendarDate.fromDateTime((widget.today ?? DateTime.now)());

  PendingAnimalRegistration? get _pending => _operationId == null
      ? null
      : widget.registrations.find(
          widget.accountId,
          widget.ranchId,
          _operationId!,
        );

  @override
  void initState() {
    super.initState();
    widget.registrations.addListener(_registrationsChanged);
    _operationId = widget.operationId;
    final operationId = _operationId;
    if (operationId != null) {
      final inFlight = widget.registrations.inFlight(operationId);
      if (inFlight != null) {
        _submitting = true;
        unawaited(_awaitResult(inFlight));
      }
    }
    unawaited(_loadCatalogs());
  }

  @override
  void dispose() {
    widget.registrations.removeListener(_registrationsChanged);
    _scroll.dispose();
    // Los de madre y padre los libera su propio estado.
    for (final controller in _textControllers.take(11)) {
      controller.dispose();
    }
    _mother.dispose();
    _father.dispose();
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _registrationsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadCatalogs() async {
    setState(() {
      _catalogsLoading = true;
      _catalogFailure = null;
    });
    final breeds = await widget.service.loadCatalog(CatalogKind.breed);
    final colors = breeds is AnimalCatalogLoaded
        ? await widget.service.loadCatalog(CatalogKind.color)
        : null;
    if (!mounted) return;
    setState(() {
      _catalogsLoading = false;
      if (breeds case AnimalCatalogLoaded(:final catalog)) _breeds = catalog;
      if (colors case AnimalCatalogLoaded(:final catalog)) _colors = catalog;
      _catalogFailure = switch ((breeds, colors)) {
        (final AnimalCatalogFailed failure, _) => failure,
        (_, final AnimalCatalogFailed failure) => failure,
        _ => null,
      };
    });
  }

  bool get _hasInput =>
      _sex != null ||
      _breed != null ||
      _color != null ||
      _entryReason != null ||
      _birthKind != null ||
      _weightKind != null ||
      _mother.choice != null ||
      _father.choice != null ||
      _ownerConfirmed ||
      _textControllers.any((controller) => controller.text.trim().isNotEmpty);

  AnimalRegistrationDraft _buildDraft() => AnimalRegistrationDraft(
    folio: _folio.text,
    sex: _sex,
    sexReason: _sexReason.text,
    breedCode: _breed,
    colorCode: _color,
    entryReason: _entryReason,
    entryDate: _entryDate.text,
    birthKind: _birthKind,
    birthDate: _birthDate.text,
    ageYears: _ageYears.text,
    ageMonths: _ageMonths.text,
    estimationDate: _estimationDate.text,
    birthReason: _birthReason.text,
    weightKind: _weightKind,
    weight: _weight.text,
    weightDate: _weightDate.text,
    weightReason: _weightReason.text,
    mother: _mother.toInput(),
    father: _father.toInput(),
    ownerId: _ownerConfirmed ? widget.accountId : null,
  );

  /// Vuelve a mostrar en el formulario un borrador ya enviado, para
  /// corregirlo tras un rechazo conocido.
  void _loadDraft(AnimalRegistrationDraft draft) {
    _folio.text = draft.folio;
    _sex = draft.sex;
    _sexReason.text = draft.sexReason;
    _breed = draft.breedCode;
    _color = draft.colorCode;
    _entryReason = draft.entryReason;
    _entryDate.text = draft.entryDate;
    _birthKind = draft.birthKind;
    _birthDate.text = draft.birthDate;
    _ageYears.text = draft.ageYears;
    _ageMonths.text = draft.ageMonths;
    _estimationDate.text = draft.estimationDate;
    _birthReason.text = draft.birthReason;
    _weightKind = draft.weightKind;
    _weight.text = draft.weight;
    _weightDate.text = draft.weightDate;
    _weightReason.text = draft.weightReason;
    _mother.load(draft.mother);
    _father.load(draft.father);
    _ownerConfirmed = draft.ownerId != null;
    _formGeneration++;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final registrations = widget.registrations;
    final pending = _pending;
    final Future<AnimalRegistrationResult> sending;
    AnimalRegistrationDraft draft;
    if (pending != null) {
      // Resultado desconocido: solo cabe reenviar lo mismo con el mismo
      // identificador.
      draft = pending.draft;
      sending = registrations.retry(
        widget.service,
        accountId: widget.accountId,
        ranchId: widget.ranchId,
        operationId: pending.operationId,
      );
    } else {
      draft = _buildDraft();
      final errors = draft.validate(_today);
      if (errors.isEmpty &&
          registrations.folioAwaitingResult(
            widget.accountId,
            widget.ranchId,
            draft.folio,
          )) {
        errors[AnimalFormField.folio] =
            'Ya hay un alta con este folio esperando resultado. Reinténtala '
            'desde «Animales» antes de capturarla otra vez.';
      }
      if (errors.isNotEmpty) {
        setState(() {
          _errors = errors;
          _notice = const _Notice(
            kind: StatusKind.error,
            title: 'Revisa los datos marcados.',
            message:
                'Hay datos que faltan o no cumplen el formato. Lo que '
                'escribiste se conserva.',
          );
        });
        _revealFirstError();
        return;
      }
      sending = registrations.register(
        widget.service,
        accountId: widget.accountId,
        ranchId: widget.ranchId,
        draft: draft,
      );
      // El alta quedó registrada antes de enviarse: es la última de este
      // rancho y cuenta.
      _operationId = registrations
          .pendingFor(widget.accountId, widget.ranchId)
          .last
          .operationId;
    }
    setState(() {
      _submitting = true;
      _notice = null;
      _errors = const {};
    });
    await _awaitResult(sending, draft: draft);
  }

  Future<void> _awaitResult(
    Future<AnimalRegistrationResult> sending, {
    AnimalRegistrationDraft? draft,
  }) async {
    final frozen = draft ?? _pending?.draft;
    AnimalRegistrationResult result;
    try {
      result = await sending;
    } catch (error, stack) {
      // `PendingAnimalRegistrations` ya dejó el alta en duda; el fallo se
      // informa sin dejar el formulario «Enviando».
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'OviMobile',
          context: ErrorDescription('al enviar el alta de un animal'),
        ),
      );
      result = const AnimalRegistrationFailed(
        message: UserMessage(
          title: 'Ocurrió un problema al enviar los datos.',
          action: 'Intenta de nuevo.',
        ),
        kind: AnimalRegistrationFailureKind.outcomeUnknown,
      );
    }
    if (!mounted) return;
    switch (result) {
      case AnimalRegistered() || AnimalRegistrationUnderReview():
        Navigator.of(context).pop(result);
      case AnimalRegistrationRejected(
        :final fieldMessages,
        :final generalMessages,
        :final folioConflict,
        :final supportReference,
      ):
        setState(() {
          _submitting = false;
          _operationId = null;
          if (frozen != null) _loadDraft(frozen);
          _errors = Map.of(fieldMessages);
          _notice = _Notice(
            kind: StatusKind.error,
            title: folioConflict
                ? 'El animal no se registró: el folio ya está ocupado.'
                : 'El animal no se registró. Revisa los datos.',
            message: [
              ...generalMessages,
              if (fieldMessages.isNotEmpty)
                'Corrige lo que se indica en cada dato marcado y toca '
                    '«$registerAnimalLabel» de nuevo.',
              'Lo que escribiste se conserva.',
            ].join(' '),
            supportReference: supportReference,
          );
        });
        if (fieldMessages.isEmpty) {
          _scrollToTop();
        } else {
          _revealFirstError();
        }
      case final AnimalRegistrationConflict conflict:
        // ADR-005: se conserva el primer resultado. Este contenido ya no se
        // puede enviar; solo cabe revisar lo registrado.
        setState(() {
          _submitting = false;
          _operationId = null;
          _conflict = conflict;
          _conflictDraft = frozen;
        });
        _scrollToTop();
      case AnimalRegistrationFailed() when _pending != null:
        // El alta se conserva (en duda, o sin procesar por 401/429): el
        // formulario sigue en solo lectura con «Reintentar el envío».
        setState(() => _submitting = false);
        _scrollToTop();
      case AnimalRegistrationFailed(:final message, :final supportReference):
        // Solo llega aquí un rechazo 4xx de un alta que nunca estuvo en
        // duda: el servidor no la aplicó.
        setState(() {
          _submitting = false;
          _operationId = null;
          if (frozen != null) _loadDraft(frozen);
          _notice = _Notice(
            kind: StatusKind.error,
            title: message.title,
            message:
                '${message.action} El animal no se registró. Lo que '
                'escribiste se conserva.',
            supportReference: supportReference,
          );
        });
        _scrollToTop();
    }
  }

  Future<void> _searchParent(
    _ParentState parent, {
    required bool female,
  }) async {
    final folio = parent.folio.text;
    final folioField = female
        ? AnimalFormField.motherFolio
        : AnimalFormField.fatherFolio;
    if (!isValidFolio(folio)) {
      setState(() {
        parent.match = null;
        _errors = {..._errors, folioField: folioFormatMessage};
      });
      return;
    }
    setState(() {
      parent.searching = true;
      parent.match = null;
      parent.searchMessage = null;
      _errors = Map.of(_errors)..remove(folioField);
    });
    final result = await widget.service.listAnimals(
      ranchId: widget.ranchId,
      folio: folio,
      pageSize: 1,
    );
    if (!mounted) return;
    setState(() {
      parent.searching = false;
      switch (result) {
        case AnimalListLoaded(:final animals) when animals.isEmpty:
          _errors = {
            ..._errors,
            folioField: 'No hay un animal con ese folio en este rancho.',
          };
        case AnimalListLoaded(:final animals):
          final found = animals.first;
          parent.match = ParentMatch(
            animalId: found.id,
            folio: found.folio,
            sex: found.sex,
          );
          parent.searchMessage =
              'Encontrado: folio ${found.folio}, ${found.sex.label.toLowerCase()}.';
        case AnimalListFailed(:final message):
          _errors = {
            ..._errors,
            folioField: '${message.title} ${message.action}',
          };
      }
    });
  }

  Future<void> _pickDate(
    TextEditingController controller,
    AnimalFormField field,
  ) async {
    final today = _today.toLocalDateTime();
    final current = CalendarDate.tryParse(controller.text.trim());
    final picked = await showDatePicker(
      context: context,
      initialDate: current != null && !current.isAfter(_today)
          ? current.toLocalDateTime()
          : today,
      firstDate: DateTime(1900),
      lastDate: today,
    );
    if (picked != null && mounted) {
      setState(() {
        controller.text = CalendarDate.fromDateTime(picked).toWire();
        _errors = Map.of(_errors)..remove(field);
      });
    }
  }

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// Lleva la vista y el foco al primer dato con problema, en el orden del
  /// formulario.
  void _revealFirstError() {
    final first = AnimalFormField.values.firstWhere(
      _errors.containsKey,
      orElse: () => AnimalFormField.folio,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final fieldContext = _fieldKeys[first]!.currentContext;
      if (fieldContext != null) {
        Scrollable.ensureVisible(
          fieldContext,
          alignment: 0.2,
          duration: const Duration(milliseconds: 200),
        );
      }
      final node = _focus[first]!;
      if (node.context != null) node.requestFocus();
    });
  }

  void _clearError(AnimalFormField field) {
    if (_errors.containsKey(field)) {
      setState(() => _errors = Map.of(_errors)..remove(field));
    }
  }

  Future<void> _confirmExit() async {
    if (_submitting) return;
    final frozen = _pending != null;
    if (!frozen && !_hasInput) {
      Navigator.of(context).pop();
      return;
    }
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(
          frozen
              ? '¿Salir sin saber si el animal se registró?'
              : '¿Salir sin registrar el animal?',
        ),
        content: Text(
          frozen
              ? 'No tienes que capturarlo otra vez: en «Animales» podrás '
                    'reintentar el mismo envío con esta cuenta y este rancho. '
                    'Si la aplicación se cierra por completo antes, ese envío '
                    'pendiente se pierde; en ese caso busca el folio en la '
                    'lista antes de capturarlo de nuevo.'
              : 'Lo que escribiste no se guardará y tendrás que capturarlo de '
                    'nuevo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(frozen ? 'Quedarme' : 'Seguir capturando'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(frozen ? 'Salir' : 'Salir sin registrar'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.of(context).pop();
  }

  // --- Piezas del formulario ----------------------------------------------

  Widget _text({
    required AnimalFormField field,
    required TextEditingController controller,
    required String label,
    String? helper,
    int? maxLength,
    int maxLines = 1,
    TextInputType? keyboardType,
    TextCapitalization capitalization = TextCapitalization.none,
    Widget? suffix,
  }) {
    return Padding(
      key: _fieldKeys[field],
      padding: const EdgeInsets.only(bottom: 16),
      child: TextField(
        controller: controller,
        focusNode: _focus[field],
        enabled: !_submitting,
        maxLength: maxLength,
        minLines: maxLines > 1 ? 2 : 1,
        maxLines: maxLines,
        keyboardType: maxLines > 1 ? TextInputType.multiline : keyboardType,
        textCapitalization: capitalization,
        onChanged: (_) {
          _clearError(field);
          setState(() {});
        },
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 4,
          errorText: _errors[field],
          errorMaxLines: 4,
          border: const OutlineInputBorder(),
          suffixIcon: suffix,
        ),
      ),
    );
  }

  Widget _date({
    required AnimalFormField field,
    required TextEditingController controller,
    required String label,
    String? helper,
  }) => _text(
    field: field,
    controller: controller,
    label: label,
    helper: helper ?? 'Formato AAAA-MM-DD, por ejemplo 2026-03-15.',
    keyboardType: TextInputType.datetime,
    suffix: IconButton(
      tooltip: 'Elegir en el calendario: $label',
      onPressed: _submitting ? null : () => _pickDate(controller, field),
      icon: const Icon(Icons.calendar_month_outlined),
    ),
  );

  Widget _reason({
    required AnimalFormField field,
    required TextEditingController controller,
    required String label,
    required String helper,
  }) => _text(
    field: field,
    controller: controller,
    label: label,
    helper: helper,
    maxLength: ReasonLimits.max,
    maxLines: 4,
    capitalization: TextCapitalization.sentences,
  );

  Widget _choice<T>({
    required AnimalFormField field,
    required String label,
    required T? value,
    required List<(T, String)> options,
    required ValueChanged<T?> onChanged,
    String? helper,
  }) {
    return Padding(
      key: _fieldKeys[field],
      padding: const EdgeInsets.only(bottom: 16),
      child: DropdownButtonFormField<T>(
        key: ValueKey('$field-$_formGeneration'),
        focusNode: _focus[field],
        initialValue: value,
        isExpanded: true,
        itemHeight: null,
        hint: const Text('Elige una opción'),
        onChanged: _submitting
            ? null
            : (selected) {
                onChanged(selected);
                _clearError(field);
              },
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 4,
          errorText: _errors[field],
          errorMaxLines: 4,
          border: const OutlineInputBorder(),
        ),
        selectedItemBuilder: (context) => [
          for (final (_, text) in options)
            Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
        items: [
          for (final (option, text) in options)
            DropdownMenuItem<T>(value: option, child: Text(text)),
        ],
      ),
    );
  }

  List<Widget> _parentSection(_ParentState parent, {required bool female}) {
    final kind = female
        ? AnimalFormField.motherKind
        : AnimalFormField.fatherKind;
    final folio = female
        ? AnimalFormField.motherFolio
        : AnimalFormField.fatherFolio;
    final certainty = female
        ? AnimalFormField.motherCertainty
        : AnimalFormField.fatherCertainty;
    final reason = female
        ? AnimalFormField.motherReason
        : AnimalFormField.fatherReason;
    final who = female ? 'Madre' : 'Padre';
    final whoLower = female ? 'la madre' : 'el padre';
    final theme = Theme.of(context);
    return [
      _choice<ParentChoice>(
        field: kind,
        label: who,
        value: parent.choice,
        options: [
          (ParentChoice.unknown, female ? 'Desconocida' : 'Desconocido'),
          (ParentChoice.internal, 'Animal de este rancho'),
          (ParentChoice.notCaptured, 'Sin capturar por ahora'),
        ],
        onChanged: (value) => setState(() => parent.choice = value),
      ),
      if (parent.choice == ParentChoice.unknown)
        _reason(
          field: reason,
          controller: parent.reason,
          label: 'Por qué se desconoce ${female ? 'la madre' : 'el padre'}',
          helper:
              'Se registra como desconocido, no como un animal externo. De '
              '10 a 1,000 caracteres.',
        ),
      if (parent.choice == ParentChoice.notCaptured)
        _reason(
          field: reason,
          controller: parent.reason,
          label: 'Por qué no se captura ahora',
          helper:
              'Quedará como dato pendiente de la ficha. De 10 a 1,000 '
              'caracteres.',
        ),
      if (parent.choice == ParentChoice.internal) ...[
        _text(
          field: folio,
          controller: parent.folio,
          label: 'Folio de $whoLower',
          helper: 'Folio exacto de un animal registrado en este rancho.',
          maxLength: 20,
          capitalization: TextCapitalization.characters,
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            onPressed: _submitting || parent.searching
                ? null
                : () => _searchParent(parent, female: female),
            icon: const Icon(Icons.search),
            label: Text('Buscar ${female ? 'madre' : 'padre'}'),
          ),
        ),
        if (parent.searching)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: LoadingView(label: 'Buscando en este rancho…'),
          ),
        if (parent.match != null &&
            normalizeFolio(parent.match!.folio) ==
                normalizeFolio(parent.folio.text) &&
            parent.searchMessage != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                parent.searchMessage!,
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
        const SizedBox(height: 16),
        _choice<ParentCertainty>(
          field: certainty,
          label: 'Certeza de la filiación',
          value: parent.certainty,
          helper:
              'La verificación genética no se ofrece: requiere evidencia que '
              'esta versión todavía no puede adjuntar.',
          options: [
            (ParentCertainty.declared, ParentCertainty.declared.label),
            (ParentCertainty.documented, ParentCertainty.documented.label),
          ],
          onChanged: (value) => setState(() => parent.certainty = value),
        ),
      ],
    ];
  }

  /// Lo que quedará pendiente según lo capturado hasta ahora.
  List<String> _pendingSummary() => [
    'Fotografía: se enviará sin fotografía.',
    if (_sex == AnimalSex.undetermined) 'Sexo: no determinado (provisional).',
    if (_birthKind == BirthInfoKind.unknown) 'Nacimiento o edad: sin dato.',
    if (_weightKind == WeightInfoKind.notWeighed) 'Peso actual: sin pesar.',
    if (_mother.choice == ParentChoice.notCaptured) 'Madre: sin capturar.',
    if (_father.choice == ParentChoice.notCaptured) 'Padre: sin capturar.',
  ];

  @override
  Widget build(BuildContext context) {
    final pending = _pending;
    final frozen = pending != null;
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmExit();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text(registerAnimalLabel)),
        body: SafeArea(
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: switch ((_conflict, _conflictDraft)) {
                (final conflict?, final draft?) => _conflictView(
                  conflict,
                  draft,
                ),
                _ => frozen ? _frozenView(pending) : _formView(),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _submitButton({required bool frozen}) => FilledButton.icon(
    onPressed: _submitting ? null : _submit,
    icon: _submitting
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(frozen ? Icons.refresh : Icons.add),
    label: Text(
      _submitting
          ? 'Enviando…'
          : (frozen ? animalRetrySubmitLabel : registerAnimalLabel),
    ),
  );

  /// Aviso del alta conservada según su historial y su última respuesta.
  StatusPanel _frozenNotice(PendingAnimalRegistration pending) {
    final sentAt = pending.firstSentAt.toLocal();
    final time =
        '${sentAt.hour.toString().padLeft(2, '0')}:'
        '${sentAt.minute.toString().padLeft(2, '0')}';
    final fixed =
        'Los datos quedaron fijos tal como se enviaron por primera vez '
        '(${formatInstantDate(pending.firstSentAt)}, $time).';
    const locked =
        'Hasta saber el resultado no puedes cambiar estos datos ni registrar '
        'otro animal con este folio.';
    final failure = pending.lastFailure;
    if (!pending.inDoubt && failure != null) {
      // 401 o 429 en un alta que nunca estuvo en duda: no se procesó.
      return StatusPanel(
        kind: StatusKind.warning,
        title: animalNotProcessedTitle,
        message: [
          failure.message.title,
          failure.message.action,
          'El servidor no procesó este envío, así que el animal no se '
              'registró con él.',
          fixed,
          'Cuando puedas, toca «$animalRetrySubmitLabel»: se manda el mismo '
              'envío con el mismo identificador.',
          locked,
        ].join(' '),
        supportReference: failure.supportReference,
        liveRegion: true,
      );
    }
    return StatusPanel(
      kind: StatusKind.warning,
      title: animalOutcomeUnknownTitle,
      message: [
        if (failure != null && !failure.outcomeUnknown) ...[
          failure.message.title,
          failure.message.action,
          'Esa respuesta no dice qué pasó con el envío anterior: sigue sin '
              'saberse si el animal se registró.',
        ] else
          ?failure?.message.title,
        fixed,
        'Toca «$animalRetrySubmitLabel»: se mandan los mismos datos con el '
            'mismo identificador y, si el animal ya se había registrado, no '
            'se registrará otro.',
        locked,
      ].join(' '),
      supportReference: failure?.supportReference,
      liveRegion: true,
    );
  }

  /// Formulario cerrado tras `409 IDEMPOTENCY_CONFLICT`: ya no se puede
  /// enviar; solo volver a la lista para revisar lo registrado.
  List<Widget> _conflictView(
    AnimalRegistrationConflict conflict,
    AnimalRegistrationDraft draft,
  ) => [
    StatusPanel(
      kind: StatusKind.warning,
      title: conflict.message.title,
      message:
          '${conflict.message.action} Este envío ya no se puede repetir. '
          'Vuelve a la lista y busca el folio ${draft.trimmedFolio} para '
          'revisar si el animal ya aparece antes de capturarlo otra vez.',
      supportReference: conflict.supportReference,
      liveRegion: true,
    ),
    const SizedBox(height: 16),
    ..._sentData(draft),
    const SizedBox(height: 16),
    FilledButton.icon(
      onPressed: () => Navigator.of(context).pop(conflict),
      icon: const Icon(Icons.list),
      label: const Text(animalBackToListLabel),
    ),
  ];

  List<Widget> _frozenView(PendingAnimalRegistration pending) => [
    if (!_submitting) ...[_frozenNotice(pending), const SizedBox(height: 16)],
    ..._sentData(pending.draft),
    const SizedBox(height: 16),
    _submitButton(frozen: true),
  ];

  /// Datos de [draft] tal como se enviaron, en solo lectura.
  List<Widget> _sentData(AnimalRegistrationDraft draft) {
    final theme = Theme.of(context);
    String parentText(ParentInput input, bool female) => switch (input.choice) {
      ParentChoice.unknown =>
        '${female ? 'Desconocida' : 'Desconocido'}. Motivo: ${input.reason.trim()}',
      ParentChoice.internal =>
        'Folio ${input.match!.folio} de este rancho '
            '(certeza ${input.certainty!.label.toLowerCase()}).',
      ParentChoice.notCaptured =>
        'Sin capturar por ahora. Motivo: ${input.reason.trim()}',
      null => 'Sin dato.',
    };
    final rows = <(String, String)>[
      ('Folio', draft.trimmedFolio),
      ('Sexo', draft.sex!.label),
      if (draft.sex == AnimalSex.undetermined)
        ('Motivo del sexo no determinado', draft.sexReason.trim()),
      ('Raza', describeCatalogCode(_breeds, draft.breedCode!)),
      ('Color', describeCatalogCode(_colors, draft.colorCode!)),
      ('Motivo de ingreso', draft.entryReason!.label),
      ('Fecha de ingreso', draft.entryDate.trim()),
      (
        'Nacimiento',
        switch (draft.birthKind!) {
          BirthInfoKind.exact => 'Fecha exacta: ${draft.birthDate.trim()}',
          BirthInfoKind.approximate =>
            'Edad aproximada: ${draft.ageYears.trim()} años y '
                '${draft.ageMonths.trim()} meses, estimada el '
                '${draft.estimationDate.trim()}',
          BirthInfoKind.unknown =>
            'No se conoce. Motivo: ${draft.birthReason.trim()}',
        },
      ),
      (
        'Peso actual',
        switch (draft.weightKind!) {
          WeightInfoKind.measured =>
            '${WeightKg.tryParse(draft.weight)!.format()} kg el '
                '${draft.weightDate.trim()}',
          WeightInfoKind.notWeighed =>
            'No se pudo pesar. Motivo: ${draft.weightReason.trim()}',
        },
      ),
      ('Madre', parentText(draft.mother, true)),
      ('Padre', parentText(draft.father, false)),
      ('Propietario', 'Tu cuenta: ${widget.accountName}'),
      ('Fotografía', 'No se envió ninguna.'),
    ];
    return [
      const SectionHeading('Datos enviados'),
      const SizedBox(height: 8),
      for (final (label, value) in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.titleSmall),
                Text(value, style: theme.textTheme.bodyLarge),
              ],
            ),
          ),
        ),
    ];
  }

  List<Widget> _formView() {
    final theme = Theme.of(context);
    final notice = _notice;
    final breeds = _breeds;
    final colors = _colors;
    if (breeds == null || colors == null) {
      final failure = _catalogFailure;
      return [
        if (_catalogsLoading || failure == null)
          const LoadingView(label: 'Cargando razas y colores…')
        else
          StatusPanel(
            kind: StatusKind.error,
            title: failure.message.title,
            message:
                '${failure.message.action} Sin los catálogos de raza y color '
                'no se puede registrar el animal.',
            supportReference: failure.supportReference,
            actionLabel: 'Reintentar',
            onAction: _loadCatalogs,
            liveRegion: true,
          ),
      ];
    }
    final summary = _pendingSummary();
    return [
      if (notice != null) ...[
        StatusPanel(
          kind: notice.kind,
          title: notice.title,
          message: notice.message,
          supportReference: notice.supportReference,
          liveRegion: true,
        ),
        const SizedBox(height: 16),
      ],
      Text(
        'Registra un animal comprado, donado o por regularización en '
        '${widget.ranchName}. Para registrarlo necesitas conexión a internet.',
        style: theme.textTheme.bodyLarge,
      ),
      const SizedBox(height: 8),
      Text(
        'Si no conoces un dato, decláralo como desconocido con su motivo: no '
        'inventes valores. La ficha quedará con esos datos pendientes.',
        style: theme.textTheme.bodyMedium,
      ),
      const SizedBox(height: 24),
      const SectionHeading('Identidad'),
      const SizedBox(height: 16),
      _text(
        field: AnimalFormField.folio,
        controller: _folio,
        label: 'Folio',
        helper:
            'De 1 a 20 letras, dígitos, guiones o guiones bajos. Se conserva '
            'tal como lo escribes, con sus ceros.',
        maxLength: 20,
        capitalization: TextCapitalization.characters,
      ),
      _choice<AnimalSex>(
        field: AnimalFormField.sex,
        label: 'Sexo',
        value: _sex,
        options: [for (final sex in AnimalSex.values) (sex, sex.label)],
        onChanged: (value) => setState(() => _sex = value),
      ),
      if (_sex == AnimalSex.undetermined)
        _reason(
          field: AnimalFormField.sexReason,
          controller: _sexReason,
          label: 'Por qué no se determinó el sexo',
          helper:
              'Con sexo no determinado la ficha solo puede ser provisional. '
              'De 10 a 1,000 caracteres.',
        ),
      _choice<String>(
        field: AnimalFormField.breed,
        label: 'Raza',
        value: _breed,
        options: [
          for (final entry in breeds.entriesForCapture(_today))
            (entry.code, entry.label),
        ],
        onChanged: (value) => setState(() => _breed = value),
      ),
      _choice<String>(
        field: AnimalFormField.color,
        label: 'Color',
        value: _color,
        helper: 'Descripción del color, no una clasificación genética.',
        options: [
          for (final entry in colors.entriesForCapture(_today))
            (entry.code, entry.label),
        ],
        onChanged: (value) => setState(() => _color = value),
      ),
      const SizedBox(height: 8),
      const SectionHeading('Ingreso'),
      const SizedBox(height: 16),
      _choice<EntryReason>(
        field: AnimalFormField.entryReason,
        label: 'Motivo de ingreso',
        value: _entryReason,
        options: [
          for (final reason in EntryReason.values) (reason, reason.label),
        ],
        onChanged: (value) => setState(() => _entryReason = value),
      ),
      _date(
        field: AnimalFormField.entryDate,
        controller: _entryDate,
        label: 'Fecha de ingreso',
      ),
      const SizedBox(height: 8),
      const SectionHeading('Nacimiento y edad'),
      const SizedBox(height: 16),
      _choice<BirthInfoKind>(
        field: AnimalFormField.birthKind,
        label: '¿Qué se sabe del nacimiento?',
        value: _birthKind,
        options: const [
          (BirthInfoKind.exact, 'Fecha exacta de nacimiento'),
          (BirthInfoKind.approximate, 'Edad aproximada en años y meses'),
          (BirthInfoKind.unknown, 'No se conoce'),
        ],
        onChanged: (value) => setState(() => _birthKind = value),
      ),
      if (_birthKind == BirthInfoKind.exact)
        _date(
          field: AnimalFormField.birthDate,
          controller: _birthDate,
          label: 'Fecha de nacimiento',
        ),
      if (_birthKind == BirthInfoKind.approximate) ...[
        Text(
          'Es una estimación: no se convertirá en una fecha de nacimiento.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        _text(
          field: AnimalFormField.ageYears,
          controller: _ageYears,
          label: 'Años',
          helper: 'Si solo conoces los meses, escribe 0.',
          keyboardType: TextInputType.number,
        ),
        _text(
          field: AnimalFormField.ageMonths,
          controller: _ageMonths,
          label: 'Meses',
          helper: 'De 0 a 11.',
          keyboardType: TextInputType.number,
        ),
        _date(
          field: AnimalFormField.estimationDate,
          controller: _estimationDate,
          label: 'Fecha de la estimación',
        ),
      ],
      if (_birthKind == BirthInfoKind.unknown)
        _reason(
          field: AnimalFormField.birthReason,
          controller: _birthReason,
          label: 'Por qué no se conoce',
          helper:
              'Quedará como dato pendiente de la ficha. De 10 a 1,000 '
              'caracteres.',
        ),
      const SizedBox(height: 8),
      const SectionHeading('Peso actual'),
      const SizedBox(height: 16),
      _choice<WeightInfoKind>(
        field: AnimalFormField.weightKind,
        label: '¿Se pesó al animal?',
        value: _weightKind,
        options: const [
          (WeightInfoKind.measured, 'Sí, capturar peso y fecha'),
          (WeightInfoKind.notWeighed, 'No se pudo pesar'),
        ],
        onChanged: (value) => setState(() => _weightKind = value),
      ),
      if (_weightKind == WeightInfoKind.measured) ...[
        _text(
          field: AnimalFormField.weight,
          controller: _weight,
          label: 'Peso en kilogramos',
          helper: 'De 0.01 a 9999.99, con hasta dos decimales.',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        _date(
          field: AnimalFormField.weightDate,
          controller: _weightDate,
          label: 'Fecha del peso',
        ),
      ],
      if (_weightKind == WeightInfoKind.notWeighed)
        _reason(
          field: AnimalFormField.weightReason,
          controller: _weightReason,
          label: 'Por qué no se pudo pesar',
          helper:
              'Quedará como dato pendiente de la ficha. De 10 a 1,000 '
              'caracteres.',
        ),
      const SizedBox(height: 8),
      const SectionHeading('Padres'),
      const SizedBox(height: 16),
      ..._parentSection(_mother, female: true),
      const SizedBox(height: 8),
      ..._parentSection(_father, female: false),
      const SizedBox(height: 8),
      const SectionHeading('Fotografía'),
      const SizedBox(height: 8),
      const StatusPanel(
        kind: StatusKind.info,
        title: 'La fotografía todavía no se puede adjuntar',
        message:
            'Esta versión aún no envía fotos: el animal se enviará sin '
            'fotografía. $animalPhotoLaterText',
      ),
      const SizedBox(height: 16),
      const SectionHeading('Propietario'),
      Padding(
        key: _fieldKeys[AnimalFormField.ownerConfirmed],
        padding: const EdgeInsets.only(top: 8),
        child: CheckboxListTile(
          focusNode: _focus[AnimalFormField.ownerConfirmed],
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _ownerConfirmed,
          onChanged: _submitting
              ? null
              : (value) => setState(() {
                  _ownerConfirmed = value ?? false;
                  _errors = Map.of(_errors)
                    ..remove(AnimalFormField.ownerConfirmed);
                }),
          title: const Text('Soy el propietario de este animal'),
          subtitle: Text(
            _errors[AnimalFormField.ownerConfirmed] ??
                'Quedará a nombre de tu cuenta: ${widget.accountName}.',
            style: _errors.containsKey(AnimalFormField.ownerConfirmed)
                ? theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  )
                : null,
          ),
        ),
      ),
      const SizedBox(height: 16),
      const SectionHeading('Antes de registrar'),
      const SizedBox(height: 8),
      Semantics(
        container: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Quedará pendiente:', style: theme.textTheme.bodyLarge),
            for (final item in summary)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('• $item', style: theme.textTheme.bodyMedium),
              ),
            const SizedBox(height: 8),
            Text(
              'La calidad final del registro (completo, provisional o '
              'pendiente de evidencia) la calcula el servidor al recibirlo.',
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _submitButton(frozen: false),
    ];
  }
}
