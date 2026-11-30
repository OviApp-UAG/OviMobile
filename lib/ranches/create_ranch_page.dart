import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../session/session_controller.dart';
import '../ui/status_views.dart';
import 'pending_ranch_creations.dart';
import 'ranch_models.dart';
import 'ranch_service.dart';

/// Zona horaria que se ofrece en la lista: identificador IANA y nombre
/// comprensible.
typedef TimezoneOption = ({String id, String label});

/// Zonas horarias de México que se ofrecen sin escribir nada.
const List<TimezoneOption> mexicoTimezones = [
  (id: 'America/Mexico_City', label: 'Centro (la mayor parte del país)'),
  (id: 'America/Cancun', label: 'Quintana Roo'),
  (
    id: 'America/Mazatlan',
    label: 'Pacífico: Baja California Sur, Nayarit y Sinaloa',
  ),
  (id: 'America/Hermosillo', label: 'Sonora'),
  (id: 'America/Tijuana', label: 'Baja California'),
  (id: 'America/Chihuahua', label: 'Chihuahua'),
  (id: 'America/Ciudad_Juarez', label: 'Frontera de Chihuahua: Ciudad Juárez'),
  (id: 'America/Ojinaga', label: 'Frontera de Chihuahua: Ojinaga'),
  (
    id: 'America/Matamoros',
    label: 'Frontera del noreste: Coahuila, Nuevo León y Tamaulipas',
  ),
];

/// Zona horaria preseleccionada.
const String defaultTimezone = 'America/Mexico_City';

/// País preseleccionado (código de dos letras del contrato).
const String defaultCountry = 'MX';

/// Título del aviso cuando no se sabe si el rancho se creó.
const String outcomeUnknownTitle = 'No sabemos si el rancho se creó.';

/// Título del aviso cuando el servidor no procesó el alta (401 o 429) y
/// nunca hubo un resultado desconocido.
const String notProcessedTitle = 'El servidor no procesó el alta del rancho.';

/// Etiqueta del botón que reenvía el alta conservada.
const String retrySubmitLabel = 'Reintentar el envío';

/// Valor de la lista que pide escribir otra zona horaria.
const String _otherTimezone = '';

/// Formulario «Crear rancho» (RF-02, REGLAS_DE_NEGOCIO 2.4, ADR-005).
///
/// Crea un rancho independiente: no pide ni ofrece afiliación. Quien lo crea
/// queda como dueño responsable; eso lo asigna el servidor. Crear un rancho
/// necesita conexión (REGLAS_DE_NEGOCIO 4.1).
///
/// El envío lo registra [creations] antes de salir, también en el teléfono.
/// Mientras [creations] conserve el alta (resultado desconocido, 401 o 429,
/// acuse sin consultar o en revisión, o cualquier 4xx sobre un alta que ya
/// estuvo en duda), el formulario muestra ese contenido congelado, sin poder
/// editarlo, y solo ofrece retomar el mismo envío; así sigue aunque la
/// persona salga y vuelva o la aplicación se cierre. Si el alta está en
/// duda, retomarla consulta primero su acuse y solo reenvía si el servidor
/// confirma que no la tiene (ADR-005). Nunca dice que el rancho «no se
/// creó» si el alta estuvo en duda, salvo que lo diga su acuse. Si la cuenta
/// en sesión deja de ser [accountId], la página se cierra y no envía nada.
///
/// Al crearse, cierra la página devolviendo el [RanchCreated].
class CreateRanchPage extends StatefulWidget {
  const CreateRanchPage({
    super.key,
    required this.service,
    required this.creations,
    required this.accountId,
  });

  final RanchService service;

  /// Altas sin resultado conocido; vive fuera del formulario.
  final PendingRanchCreations creations;

  /// Cuenta que abrió el formulario y en cuyo nombre se crea el rancho.
  final String accountId;

  @override
  State<CreateRanchPage> createState() => _CreateRanchPageState();
}

/// Aviso general en la parte superior del formulario.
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

class _CreateRanchPageState extends State<CreateRanchPage> {
  final _scroll = ScrollController();

  final _name = TextEditingController();
  final _countryCode = TextEditingController();
  final _state = TextEditingController();
  final _municipality = TextEditingController();
  final _locality = TextEditingController();
  final _locationDescription = TextEditingController();
  final _customTimezone = TextEditingController();
  final _upp = TextEditingController();
  final _address = TextEditingController();
  final _latitude = TextEditingController();
  final _longitude = TextEditingController();

  /// Lugar de cada campo en el formulario, para llevar la vista al primero
  /// con un problema.
  final Map<RanchField, GlobalKey> _fieldKeys = {
    for (final field in RanchField.values) field: GlobalKey(),
  };

  /// Foco de cada campo que se captura con teclado.
  final Map<RanchField, FocusNode> _focusNodes = {
    for (final field in RanchField.values) field: FocusNode(),
  };

  /// Foco de la casilla «otro país», para llevar ahí un error del país
  /// cuando México está seleccionado.
  final _countryChoiceFocus = FocusNode();

  /// Foco de la lista de zonas horarias.
  final _timezoneMenuFocus = FocusNode();

  bool _otherCountry = false;
  String _timezoneChoice = defaultTimezone;

  bool _submitting = false;
  Map<RanchField, String> _fieldErrors = const {};
  _Notice? _notice;

  /// Último fallo de esta pantalla que dejó el alta conservada, para
  /// explicarlo junto al contenido congelado.
  RanchCreationFailed? _lastFailure;

  SessionController? _session;

  /// La cuenta en sesión ya no es la del formulario: se está cerrando.
  bool _closing = false;

  List<TextEditingController> get _textControllers => [
    _name,
    _countryCode,
    _state,
    _municipality,
    _locality,
    _locationDescription,
    _customTimezone,
    _upp,
    _address,
    _latitude,
    _longitude,
  ];

  @override
  void initState() {
    super.initState();
    final creations = widget.creations..addListener(_creationsChanged);
    final pending = creations.pendingFor(widget.accountId);
    if (pending != null) {
      _showDraft(pending.draft);
    }
    // Un envío de esta cuenta que sigue en curso (por ejemplo, se salió y se
    // volvió a entrar mientras esperaba): se espera su resultado aquí.
    final inFlight = creations.inFlightFor(widget.accountId);
    if (inFlight != null) {
      _submitting = true;
      unawaited(_awaitResult(inFlight));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _session = SessionScope.of(context);
    if (!_closing && !_sessionIsMine) {
      // Otra cuenta no puede enviar el borrador ni el identificador de esta.
      _closing = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _closeForOtherAccount(),
      );
    }
  }

  @override
  void dispose() {
    widget.creations.removeListener(_creationsChanged);
    _scroll.dispose();
    for (final controller in _textControllers) {
      controller.dispose();
    }
    for (final node in [
      ..._focusNodes.values,
      _countryChoiceFocus,
      _timezoneMenuFocus,
    ]) {
      node.dispose();
    }
    super.dispose();
  }

  void _creationsChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  bool get _sessionIsMine {
    final state = _session?.state;
    return state is ActiveSession && state.account.id == widget.accountId;
  }

  /// Cierra el formulario, y cualquier diálogo abierto sobre él, porque la
  /// cuenta en sesión cambió.
  void _closeForOtherAccount() {
    if (!mounted) {
      return;
    }
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    if (route == null || !route.isActive) {
      return;
    }
    navigator.popUntil((candidate) => candidate == route);
    navigator.pop();
  }

  PendingRanchCreation? get _pending =>
      widget.creations.pendingFor(widget.accountId);

  bool get _hasInput =>
      _otherCountry ||
      _timezoneChoice != defaultTimezone ||
      _textControllers.any((controller) => controller.text.trim().isNotEmpty);

  /// Muestra en los campos el contenido de [draft].
  void _showDraft(RanchDraft draft) {
    _name.text = draft.name;
    _otherCountry = draft.country != defaultCountry;
    _countryCode.text = _otherCountry ? draft.country : '';
    _state.text = draft.state;
    _municipality.text = draft.municipality;
    _locality.text = draft.locality;
    _locationDescription.text = draft.locationDescription;
    final listed = mexicoTimezones.any((zone) => zone.id == draft.timezone);
    _timezoneChoice = listed ? draft.timezone : _otherTimezone;
    _customTimezone.text = listed ? '' : draft.timezone;
    _upp.text = draft.upp ?? '';
    _address.text = draft.address ?? '';
    _latitude.text = draft.latitude ?? '';
    _longitude.text = draft.longitude ?? '';
  }

  RanchDraft _buildDraft() => RanchDraft(
    name: _name.text,
    country: _otherCountry ? _countryCode.text : defaultCountry,
    state: _state.text,
    municipality: _municipality.text,
    locality: _locality.text,
    locationDescription: _locationDescription.text,
    timezone: _timezoneChoice == _otherTimezone
        ? _customTimezone.text
        : _timezoneChoice,
    upp: _upp.text,
    address: _address.text,
    latitude: _latitude.text,
    longitude: _longitude.text,
  );

  Future<void> _submit() async {
    if (_submitting || _closing || !_sessionIsMine) {
      return;
    }
    final creations = widget.creations;
    if (creations.restoreStateFor(widget.accountId) !=
        PendingRestoreState.ready) {
      // Sin saber si hay un alta guardada no se envía nada.
      return;
    }
    final Future<RanchCreationResult> sending;
    if (_pending != null) {
      // Alta conservada: solo cabe retomar la misma, con el mismo contenido
      // y el mismo identificador. Si está en duda, se consulta primero su
      // acuse.
      sending = creations.retry(widget.service, accountId: widget.accountId);
    } else {
      final draft = _buildDraft();
      final problems = draft.validate();
      if (problems.isNotEmpty) {
        setState(() {
          _notice = null;
          _fieldErrors = {
            for (final MapEntry(:key, :value) in problems.entries)
              key: describeRanchFieldProblem(key, value),
          };
        });
        _revealFirstError();
        return;
      }
      // Identificador nuevo: no hay alta en duda, así que esta es otra
      // intención (la primera, o una corrección tras un rechazo conocido).
      sending = creations.create(
        widget.service,
        accountId: widget.accountId,
        draft: draft,
      );
    }

    setState(() {
      _submitting = true;
      _notice = null;
      _fieldErrors = const {};
      _lastFailure = null;
    });
    await _awaitResult(sending);
  }

  Future<void> _awaitResult(Future<RanchCreationResult> sending) async {
    final RanchCreationResult result;
    try {
      result = await sending;
    } on Object {
      // Error de programación del servicio. [PendingRanchCreations] ya
      // conservó el alta como en duda; la pantalla deja de mostrar «enviando»
      // y el error sigue su curso para que se reporte.
      if (mounted) {
        setState(() => _submitting = false);
      }
      rethrow;
    }
    // [PendingRanchCreations] ya actualizó el alta de esta cuenta. Si la
    // pantalla se cerró o la cuenta cambió, aquí no se muestra nada.
    if (!mounted || _closing || !_sessionIsMine) {
      return;
    }

    switch (result) {
      case RanchCreated():
        Navigator.of(context).pop(result);
      case RanchRejected(:final fieldMessages, :final generalMessages):
        setState(() {
          _submitting = false;
          _fieldErrors = Map.of(fieldMessages);
          _notice = _Notice(
            kind: StatusKind.error,
            title: 'El rancho no se creó. Revisa los datos.',
            message: [
              ...generalMessages,
              if (fieldMessages.isNotEmpty)
                'Corrige lo que se indica en cada dato marcado y toca '
                    '«Crear rancho» de nuevo.',
              'Lo que escribiste se conserva.',
            ].join(' '),
          );
        });
        if (fieldMessages.isEmpty) {
          _scrollToTop();
        } else {
          _revealFirstError();
        }
      case RanchCreationConflict(:final message, :final supportReference) ||
          RanchCreationSettledByReceipt(
            :final message,
            :final supportReference,
          ):
        // Conflicto de idempotencia: el primer envío con este identificador
        // conserva su resultado, que pudo ser un rancho creado. Acuse en
        // conflicto o sin rancho consultable: el alta terminó. En todos se
        // muestra el mensaje tal cual, sin afirmar si el rancho existe.
        setState(() {
          _submitting = false;
          _notice = _Notice(
            kind: StatusKind.warning,
            title: message.title,
            message: message.action,
            supportReference: supportReference,
          );
        });
        _scrollToTop();
      case final RanchCreationFailed failure when _pending != null:
        // El alta se conserva (resultado desconocido, 401 o 429, acuse sin
        // consultar o en revisión, o un 4xx sobre un alta en duda): el aviso
        // se arma con el contenido congelado (ver [_frozenNotice]).
        setState(() {
          _submitting = false;
          _lastFailure = failure;
        });
        _scrollToTop();
      case RanchCreationFailed(:final message, :final supportReference):
        // Rechazo conocido de un alta que nunca estuvo en duda, rechazo que
        // consta en su acuse, o alta que no salió del teléfono: el servidor
        // no creó el rancho y los datos se pueden corregir.
        setState(() {
          _submitting = false;
          _notice = _Notice(
            kind: StatusKind.error,
            title: message.title,
            message:
                '${message.action} El rancho no se creó. Lo que escribiste '
                'se conserva.',
            supportReference: supportReference,
          );
        });
        _scrollToTop();
    }
  }

  _Notice _frozenNotice(PendingRanchCreation pending) {
    final localizations = MaterialLocalizations.of(context);
    final sentAt = pending.firstSentAt.toLocal();
    final when =
        '${localizations.formatFullDate(sentAt)}, '
        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(sentAt))}';
    final failure = _lastFailure;
    final frozenData =
        'Los datos quedaron fijos tal como se enviaron por primera vez '
        '($when).';
    if (!pending.inDoubt) {
      // Todos los envíos recibieron 401 o 429: el servidor no procesó el
      // alta. Se repite la misma solicitud, no una nueva.
      return _Notice(
        kind: StatusKind.warning,
        title: notProcessedTitle,
        message: [
          if (failure != null) ...[
            failure.message.title,
            failure.message.action,
          ],
          frozenData,
          'Cuando puedas, toca «$retrySubmitLabel»: se manda el mismo envío, '
              'con los mismos datos y el mismo identificador.',
          'Hasta saber el resultado no puedes cambiar los datos ni crear otro '
              'rancho.',
        ].join(' '),
        supportReference: failure?.supportReference,
      );
    }
    return _Notice(
      kind: StatusKind.warning,
      title: outcomeUnknownTitle,
      message: [
        if (failure != null)
          ...switch (failure.kind) {
            RanchCreationFailureKind.outcomeUnknown => [failure.message.title],
            // No se pudo consultar el acuse: no salió nada del teléfono.
            RanchCreationFailureKind.resultUnavailable => [
              'No se pudo consultar si el rancho ya se creó.',
              failure.message.title,
              failure.message.action,
              'No se envió nada de nuevo: primero hay que saber qué pasó con '
                  'el primer envío.',
            ],
            RanchCreationFailureKind.underReview ||
            RanchCreationFailureKind.notResolved ||
            RanchCreationFailureKind.notSent => [
              failure.message.title,
              failure.message.action,
            ],
            // 401, 429 u otro 4xx al reenviar un alta en duda: la respuesta
            // habla de este reintento, no del primer envío.
            RanchCreationFailureKind.retryLater ||
            RanchCreationFailureKind.knownRejection => [
              failure.message.title,
              failure.message.action,
              'Esa respuesta no dice qué pasó con el primer envío: sigue sin '
                  'saberse si el rancho se creó.',
            ],
          },
        frozenData,
        'Toca «$retrySubmitLabel»: primero se consulta al servidor si el '
            'rancho ya se creó. Solo si no lo tiene registrado se mandan otra '
            'vez los mismos datos con el mismo identificador, así que no se '
            'creará otro.',
        'Hasta saber el resultado no puedes cambiar los datos ni crear otro '
            'rancho.',
      ].join(' '),
      supportReference: failure?.supportReference,
    );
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

  /// Lleva la vista y el foco al primer campo con problema, en el orden del
  /// formulario.
  void _revealFirstError() {
    final first = RanchField.values.firstWhere(
      _fieldErrors.containsKey,
      orElse: () => RanchField.name,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final fieldContext = _fieldKeys[first]!.currentContext;
      if (fieldContext != null) {
        Scrollable.ensureVisible(
          fieldContext,
          alignment: 0.2,
          duration: const Duration(milliseconds: 200),
        );
      }
      // México y las zonas de la lista no tienen campo de texto: el foco va
      // al control que permite cambiarlos.
      final node = switch (first) {
        RanchField.country when !_otherCountry => _countryChoiceFocus,
        RanchField.timezone when _timezoneChoice != _otherTimezone =>
          _timezoneMenuFocus,
        _ => _focusNodes[first]!,
      };
      if (node.context != null) {
        node.requestFocus();
      }
    });
  }

  void _clearError(Iterable<RanchField> fields) {
    if (fields.any(_fieldErrors.containsKey)) {
      setState(() {
        _fieldErrors = Map.of(_fieldErrors)
          ..removeWhere((field, _) => fields.contains(field));
      });
    }
  }

  Future<void> _confirmExit() async {
    if (_submitting) {
      // Mientras se envía no se sale: se perdería saber si se creó.
      return;
    }
    final pending = _pending;
    final frozen = pending != null;
    if (!frozen && !_hasInput) {
      Navigator.of(context).pop();
      return;
    }
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => frozen && !pending.inDoubt
          ? AlertDialog(
              scrollable: true,
              title: const Text('¿Salir sin enviar el rancho?'),
              content: const Text(
                'El servidor todavía no procesó el alta. No tienes que '
                'capturarla otra vez: queda guardada en este teléfono y, al '
                'volver a «Crear rancho» con esta cuenta, podrás reintentar '
                'el mismo envío, aunque cierres la aplicación.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Quedarme'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Salir'),
                ),
              ],
            )
          : frozen
          ? AlertDialog(
              // Texto largo: con letra grande debe poder desplazarse.
              scrollable: true,
              title: const Text('¿Salir sin saber si el rancho se creó?'),
              content: const Text(
                'Todavía no sabemos si el rancho se creó. No tienes que '
                'capturarlo otra vez: el alta queda guardada en este teléfono '
                'y, al volver a «Crear rancho» con esta cuenta, podrás '
                'consultar su resultado, aunque cierres la aplicación.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Quedarme'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Salir'),
                ),
              ],
            )
          : AlertDialog(
              title: const Text('¿Salir sin crear el rancho?'),
              content: const Text(
                'Lo que escribiste no se guardará y tendrás que capturarlo de '
                'nuevo.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Seguir capturando'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Salir sin crear'),
                ),
              ],
            ),
    );
    if (leave == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  Widget _textField({
    required RanchField field,
    required TextEditingController controller,
    required String label,
    String? helper,
    int? maxLength,
    int minLines = 1,
    int maxLines = 1,
    TextInputType? keyboardType,
    TextCapitalization capitalization = TextCapitalization.sentences,
    Iterable<RanchField>? clears,
    bool keyed = true,
  }) {
    return Padding(
      // El país y la zona horaria ya marcan su lugar en el contenedor.
      key: keyed ? _fieldKeys[field] : null,
      padding: const EdgeInsets.only(bottom: 16),
      child: TextField(
        controller: controller,
        focusNode: _focusNodes[field],
        enabled: !_submitting && !_closing,
        // Con resultado desconocido el contenido está congelado: se puede
        // leer, no cambiar.
        readOnly: _pending != null,
        maxLength: maxLength,
        minLines: minLines,
        maxLines: maxLines,
        keyboardType: maxLines > 1 ? TextInputType.multiline : keyboardType,
        textCapitalization: capitalization,
        textInputAction: maxLines > 1
            ? TextInputAction.newline
            : TextInputAction.next,
        onChanged: (_) => _clearError(clears ?? [field]),
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 4,
          errorText: _fieldErrors[field],
          errorMaxLines: 4,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pending = _pending;
    final frozen = pending != null;
    final notice = frozen && !_submitting ? _frozenNotice(pending) : _notice;
    final countryError = _fieldErrors[RanchField.country];
    // Casilla y lista: no se pueden cambiar mientras se envía, con el
    // contenido congelado o con la página cerrándose.
    final locked = _submitting || frozen || _closing;

    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _confirmExit();
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Crear rancho')),
        body: SafeArea(
          // Todo el formulario se construye a la vez: así se puede llevar la
          // vista a cualquier campo con problema.
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                  'Registra un rancho propio. No necesitas pertenecer a una '
                  'asociación. Tú quedarás como dueño responsable del rancho.',
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  'Para crearlo necesitas conexión a internet.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 24),
                const SectionHeading('Datos del rancho'),
                const SizedBox(height: 16),
                _textField(
                  field: RanchField.name,
                  controller: _name,
                  label: 'Nombre del rancho',
                  maxLength: RanchLimits.nameMax,
                  capitalization: TextCapitalization.words,
                ),
                // País: México por omisión; otro país se indica con su código.
                KeyedSubtree(
                  key: _fieldKeys[RanchField.country],
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // El error del país con México seleccionado se anuncia
                      // como error del control, no solo con color.
                      InputDecorator(
                        decoration: InputDecoration(
                          labelText: 'País',
                          errorText: _otherCountry ? null : countryError,
                          errorMaxLines: 4,
                          border: const OutlineInputBorder(),
                        ),
                        child: Text(
                          _otherCountry ? 'Otro país' : 'México',
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                      CheckboxListTile(
                        focusNode: _countryChoiceFocus,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _otherCountry,
                        onChanged: locked
                            ? null
                            : (value) => setState(() {
                                _otherCountry = value ?? false;
                                _fieldErrors = Map.of(_fieldErrors)
                                  ..remove(RanchField.country);
                              }),
                        title: const Text('El rancho está en otro país'),
                      ),
                      if (_otherCountry)
                        _textField(
                          field: RanchField.country,
                          controller: _countryCode,
                          label: 'Código del país',
                          helper:
                              'Dos letras, por ejemplo GT para Guatemala o US '
                              'para Estados Unidos.',
                          maxLength: 2,
                          capitalization: TextCapitalization.characters,
                          keyed: false,
                        )
                      else
                        const SizedBox(height: 8),
                    ],
                  ),
                ),
                _textField(
                  field: RanchField.state,
                  controller: _state,
                  label: 'Estado',
                  maxLength: RanchLimits.placeMax,
                  capitalization: TextCapitalization.words,
                ),
                _textField(
                  field: RanchField.municipality,
                  controller: _municipality,
                  label: 'Municipio',
                  maxLength: RanchLimits.placeMax,
                  capitalization: TextCapitalization.words,
                ),
                _textField(
                  field: RanchField.locality,
                  controller: _locality,
                  label: 'Localidad',
                  helper: 'Pueblo, ejido, ranchería o comunidad.',
                  maxLength: RanchLimits.placeMax,
                  capitalization: TextCapitalization.words,
                ),
                _textField(
                  field: RanchField.locationDescription,
                  controller: _locationDescription,
                  label: 'Cómo llegar',
                  helper:
                      'Referencias para ubicar el rancho, por ejemplo: '
                      'camino de terracería después de la presa.',
                  maxLength: RanchLimits.locationDescriptionMax,
                  minLines: 3,
                  maxLines: 6,
                ),
                Padding(
                  key: _fieldKeys[RanchField.timezone],
                  padding: const EdgeInsets.only(bottom: 16),
                  child: DropdownButtonFormField<String>(
                    focusNode: _timezoneMenuFocus,
                    initialValue: _timezoneChoice,
                    isExpanded: true,
                    itemHeight: null,
                    onChanged: locked
                        ? null
                        : (value) => setState(() {
                            _timezoneChoice = value ?? defaultTimezone;
                            _fieldErrors = Map.of(_fieldErrors)
                              ..remove(RanchField.timezone);
                          }),
                    decoration: InputDecoration(
                      labelText: 'Zona horaria',
                      helperText:
                          'Las fechas de tu rancho se calculan con esta zona.',
                      helperMaxLines: 3,
                      errorText: _timezoneChoice == _otherTimezone
                          ? null
                          : _fieldErrors[RanchField.timezone],
                      errorMaxLines: 4,
                      border: const OutlineInputBorder(),
                    ),
                    selectedItemBuilder: (context) => [
                      for (final option in mexicoTimezones)
                        Text(
                          option.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      const Text(
                        'Otra zona',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    items: [
                      for (final option in mexicoTimezones)
                        DropdownMenuItem(
                          value: option.id,
                          child: Text(option.label),
                        ),
                      const DropdownMenuItem(
                        value: _otherTimezone,
                        child: Text('Otra zona (escribirla)'),
                      ),
                    ],
                  ),
                ),
                if (_timezoneChoice == _otherTimezone)
                  _textField(
                    field: RanchField.timezone,
                    controller: _customTimezone,
                    label: 'Otra zona horaria',
                    helper:
                        'Escríbela como en este ejemplo: America/Guatemala.',
                    maxLength: RanchLimits.timezoneMax,
                    keyboardType: TextInputType.text,
                    capitalization: TextCapitalization.none,
                    keyed: false,
                  ),
                const SizedBox(height: 8),
                const SectionHeading('Datos opcionales'),
                const SizedBox(height: 8),
                Text(
                  'Puedes dejar vacío todo lo de esta sección. La dirección y '
                  'las coordenadas son privadas.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                _textField(
                  field: RanchField.upp,
                  controller: _upp,
                  label: 'UPP (opcional)',
                  helper:
                      'Escríbela solo si tu rancho ya tiene una. OviApp no la '
                      'genera ni la verifica.',
                  maxLength: RanchLimits.uppMax,
                  capitalization: TextCapitalization.characters,
                ),
                _textField(
                  field: RanchField.address,
                  controller: _address,
                  label: 'Dirección (opcional)',
                  maxLength: RanchLimits.addressMax,
                  minLines: 2,
                  maxLines: 4,
                ),
                _textField(
                  field: RanchField.latitude,
                  controller: _latitude,
                  label: 'Latitud (opcional)',
                  helper:
                      'Escribe la latitud y la longitud, o deja las dos '
                      'vacías. Ejemplo: 20.6767',
                  keyboardType: const TextInputType.numberWithOptions(
                    signed: true,
                    decimal: true,
                  ),
                  capitalization: TextCapitalization.none,
                  clears: const [RanchField.latitude, RanchField.longitude],
                ),
                _textField(
                  field: RanchField.longitude,
                  controller: _longitude,
                  label: 'Longitud (opcional)',
                  helper: 'Ejemplo: -103.3476',
                  keyboardType: const TextInputType.numberWithOptions(
                    signed: true,
                    decimal: true,
                  ),
                  capitalization: TextCapitalization.none,
                  clears: const [RanchField.latitude, RanchField.longitude],
                ),
                const SizedBox(height: 8),
                // Una sola acción principal: crear, o con el contenido
                // congelado, reintentar el mismo envío.
                FilledButton.icon(
                  onPressed: _submitting || _closing ? null : _submit,
                  icon: _submitting
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(frozen ? Icons.refresh : Icons.add_home_outlined),
                  label: Text(
                    _submitting
                        ? 'Creando rancho…'
                        : (frozen ? retrySubmitLabel : 'Crear rancho'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Explica en lenguaje llano por qué [field] no pasa la validación local.
String describeRanchFieldProblem(RanchField field, RanchFieldProblem problem) {
  return switch (problem) {
    RanchFieldProblem.required => switch (field) {
      RanchField.name => 'Escribe el nombre del rancho.',
      RanchField.country => 'Escribe el código del país.',
      RanchField.state => 'Escribe el estado.',
      RanchField.municipality => 'Escribe el municipio.',
      RanchField.locality => 'Escribe la localidad.',
      RanchField.locationDescription =>
        'Escribe cómo llegar o alguna referencia del lugar.',
      RanchField.timezone => 'Elige o escribe la zona horaria.',
      _ => 'Este dato es obligatorio.',
    },
    RanchFieldProblem.tooShort =>
      'Escribe al menos ${RanchLimits.nameMin} letras.',
    RanchFieldProblem.tooLong =>
      'Máximo ${_withThousands(_maxLength(field))} caracteres.',
    RanchFieldProblem.invalidFormat => switch (field) {
      RanchField.country =>
        'Escribe las dos letras del código del país, por ejemplo GT.',
      RanchField.timezone =>
        'Escribe la zona como en el ejemplo: America/Guatemala.',
      RanchField.latitude || RanchField.longitude =>
        'Escribe un número con punto decimal y hasta '
            '${RanchLimits.coordinateDecimals} decimales, por ejemplo '
            '20.6767.',
      _ => 'Revisa lo que escribiste.',
    },
    RanchFieldProblem.outOfRange =>
      field == RanchField.latitude
          ? 'La latitud va de -90 a 90.'
          : 'La longitud va de -180 a 180.',
    RanchFieldProblem.incompletePair =>
      'Escribe la latitud y la longitud, o deja las dos vacías.',
  };
}

int _maxLength(RanchField field) => switch (field) {
  RanchField.name => RanchLimits.nameMax,
  RanchField.timezone => RanchLimits.timezoneMax,
  RanchField.upp => RanchLimits.uppMax,
  RanchField.address => RanchLimits.addressMax,
  RanchField.locationDescription => RanchLimits.locationDescriptionMax,
  _ => RanchLimits.placeMax,
};

/// Número con separador de miles como se escribe en México: 1,000.
String _withThousands(int value) => value.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => ',',
);
