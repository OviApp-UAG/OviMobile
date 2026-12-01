/// Formulario «Solicitar afiliación» (`POST R/affiliations/`).
///
/// REGLAS_DE_NEGOCIO 2.4: «El dueño solicita afiliación, identifica
/// asociación y datos que comparte, y acepta sus condiciones.» Antes de
/// enviar, la pantalla muestra exactamente qué se comparte.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/user_messages.dart';
import '../navigation/context_bar.dart';
import '../session/session_controller.dart';
import '../session/session_models.dart';
import '../ui/status_views.dart';
import 'affiliation_models.dart';
import 'affiliation_scope.dart';
import 'affiliation_service.dart';
import 'affiliation_texts.dart';
import 'pending_affiliation_writes.dart';

/// Etiqueta del botón que envía la solicitud.
const String submitAffiliationRequestAction = 'Enviar solicitud de afiliación';

/// Mensaje cuando falta elegir la asociación.
const String chooseAssociationMessage =
    'Elige la asociación a la que quieres afiliar el rancho.';

/// Mensaje cuando falta aceptar las condiciones.
const String acceptTermsMessage =
    'Para enviar la solicitud debes aceptar las condiciones de afiliación.';

/// Pide la afiliación del rancho [ranch] a una asociación.
///
/// Al cerrarse devuelve el resultado de la escritura, o `null` si la persona
/// salió sin enviar. Un rechazo de los datos (400) se corrige aquí mismo; los
/// demás resultados los muestra la pantalla de afiliación, que es también
/// donde queda el aviso de una solicitud sin resultado conocido.
class RequestAffiliationPage extends StatefulWidget {
  const RequestAffiliationPage({
    super.key,
    required this.service,
    required this.writes,
    required this.termsVersion,
    required this.accountId,
    required this.ranch,
    this.pendingAssociationIds = const {},
  });

  final AffiliationService service;
  final PendingAffiliationWrites writes;

  /// Versión vigente de las condiciones. Sin ella no se puede enviar.
  final String? termsVersion;

  final String accountId;
  final Ranch ranch;

  /// Asociaciones con las que el rancho ya tiene una solicitud pendiente.
  final Set<String> pendingAssociationIds;

  @override
  State<RequestAffiliationPage> createState() => _RequestAffiliationPageState();
}

class _RequestAffiliationPageState extends State<RequestAffiliationPage> {
  final TextEditingController _search = TextEditingController();
  final ScrollController _scroll = ScrollController();

  final List<AssociationSummary> _associations = [];
  AssociationListFailed? _directoryFailure;
  bool _directoryLoading = true;
  bool _directoryHasNext = false;
  int _directoryPage = 0;
  String? _directoryFilter;
  String? _searchError;
  int _directoryToken = 0;

  AssociationSummary? _selected;
  final Set<SharedSection> _optional = {};
  bool _accepted = false;
  bool _submitting = false;

  Map<AffiliationField, String> _fieldErrors = const {};
  ({StatusKind kind, String title, String message, String? reference})? _notice;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDirectory(reset: true));
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _sessionMatches {
    final state = SessionScope.of(context).state;
    return state is ActiveSession &&
        state.account.id == widget.accountId &&
        state.activeRanch?.id == widget.ranch.id &&
        state.effectivePermissions.contains(affiliationRequestGrant);
  }

  /// Lee el directorio institucional. Con [reset] empieza de la primera
  /// página con el filtro actual; sin él, agrega la página siguiente.
  Future<void> _loadDirectory({required bool reset}) async {
    final token = ++_directoryToken;
    final page = reset ? 1 : _directoryPage + 1;
    setState(() {
      _directoryLoading = true;
      _directoryFailure = null;
      if (reset) {
        _associations.clear();
        _directoryHasNext = false;
        _directoryPage = 0;
      }
    });
    AssociationListResult result;
    try {
      result = await widget.service.listAssociations(
        name: _directoryFilter,
        page: page,
      );
    } on Exception {
      result = const AssociationListFailed(
        message: UserMessage(
          title: 'Ocurrió un problema al consultar las asociaciones.',
          action: 'Intenta de nuevo.',
        ),
      );
    }
    if (!mounted || token != _directoryToken) {
      return;
    }
    setState(() {
      _directoryLoading = false;
      switch (result) {
        case AssociationListLoaded(:final associations, :final hasNext):
          _associations.addAll(associations);
          _directoryHasNext = hasNext;
          _directoryPage = page;
          // Una asociación elegida que ya no está en la lista deja de
          // estarlo: lo que se envía siempre está a la vista.
          if (_selected != null &&
              !_associations.any((a) => a.id == _selected!.id)) {
            _selected = null;
          }
        case AssociationListFailed():
          _directoryFailure = result;
      }
    });
  }

  void _applySearch() {
    final text = _search.text.trim();
    final length = text.runes.length;
    if (text.isNotEmpty && (length < 2 || length > 120)) {
      setState(
        () => _searchError = 'Escribe de 2 a 120 caracteres del nombre.',
      );
      return;
    }
    setState(() {
      _searchError = null;
      _directoryFilter = text.isEmpty ? null : text;
    });
    unawaited(_loadDirectory(reset: true));
  }

  Future<void> _submit() async {
    final termsVersion = widget.termsVersion;
    final selected = _selected;
    if (_submitting || termsVersion == null) {
      return;
    }
    final errors = <AffiliationField, String>{
      if (selected == null)
        AffiliationField.association: chooseAssociationMessage,
      if (!_accepted) AffiliationField.termsAccepted: acceptTermsMessage,
    };
    if (errors.isNotEmpty || selected == null) {
      setState(() {
        _fieldErrors = errors;
        _notice = (
          kind: StatusKind.error,
          title: 'Falta completar la solicitud.',
          message: errors.values.join(' '),
          reference: null,
        );
      });
      _scrollToTop();
      return;
    }
    if (!_sessionMatches) {
      // La sesión ya no es la que abrió el formulario: no se envía nada.
      Navigator.of(context).pop();
      return;
    }
    final writes = widget.writes;
    if (writes.restoreStateFor(widget.accountId, widget.ranch.id) !=
            AffiliationRestoreState.ready ||
        writes.pendingFor(widget.accountId, widget.ranch.id) != null ||
        writes.inFlightFor(widget.accountId, widget.ranch.id) != null) {
      // Ya hay una escritura sin resultado en este rancho: se retoma en la
      // pantalla de afiliación, nunca con otra operación.
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _submitting = true;
      _fieldErrors = const {};
      _notice = null;
    });
    final AffiliationWriteResult result;
    try {
      result = await writes.start(
        widget.service,
        accountId: widget.accountId,
        ranchId: widget.ranch.id,
        draft: AffiliationRequestDraft(
          associationId: selected.id,
          associationName: selected.name,
          optionalSections: _optional,
          termsVersion: termsVersion,
        ),
      );
    } finally {
      // También si el envío lanza: el formulario nunca se queda «enviando»
      // sin salida. La escritura ya quedó registrada fuera de él.
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
    if (!mounted) {
      return;
    }
    switch (result) {
      case AffiliationWriteRejected(:final fieldMessages, :final summary):
        setState(() {
          _submitting = false;
          _fieldErrors = fieldMessages;
          _notice = (
            kind: StatusKind.error,
            title: 'El servidor rechazó la solicitud. No se registró nada.',
            message: summary.isEmpty
                ? 'Revisa los datos e intenta de nuevo.'
                : summary,
            reference: null,
          );
        });
        _scrollToTop();
      case AffiliationWriteFailed(
        kind: AffiliationFailureKind.notSent,
        :final message,
      ):
        setState(() {
          _submitting = false;
          _notice = (
            kind: StatusKind.error,
            title: message.title,
            message: message.action,
            reference: null,
          );
        });
        _scrollToTop();
      case AffiliationWriteDone() ||
          AffiliationWriteConflict() ||
          AffiliationWriteFailed():
        Navigator.of(context).pop(result);
    }
  }

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(0);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final termsVersion = widget.termsVersion;
    final notice = _notice;
    final selected = _selected;
    final locked = _submitting;
    final shared = [
      for (final section in SharedSection.values)
        if (!section.optional || _optional.contains(section)) section,
    ];

    return PopScope<Object?>(
      // Con el envío en curso no se sale: su resultado se muestra aquí o en
      // la pantalla de afiliación.
      canPop: !_submitting,
      child: Scaffold(
        appBar: AppBar(title: const Text(requestAffiliationAction)),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ContextBar(),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (notice != null) ...[
                            StatusPanel(
                              kind: notice.kind,
                              title: notice.title,
                              message: notice.message,
                              supportReference: notice.reference,
                              liveRegion: true,
                            ),
                            const SizedBox(height: 16),
                          ],
                          Text(
                            'Pide a una asociación que afilie a '
                            '${widget.ranch.name}. La asociación acepta o '
                            'rechaza la solicitud.',
                            style: theme.textTheme.bodyLarge,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '$affiliationDoesNotBlockText Para enviarla '
                            'necesitas conexión a internet.',
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 24),
                          const SectionHeading('Asociación'),
                          const SizedBox(height: 12),
                          ..._directory(theme, locked: locked),
                          const SizedBox(height: 24),
                          const SectionHeading('Datos que compartes'),
                          const SizedBox(height: 8),
                          Text(
                            'Toda afiliación comparte con la asociación el '
                            'expediente institucional del rancho:',
                            style: theme.textTheme.bodyMedium,
                          ),
                          for (final section in SharedSection.institutional)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                '• ${section.label}',
                                style: theme.textTheme.bodyMedium,
                              ),
                            ),
                          const SizedBox(height: 12),
                          Text(
                            'Estas secciones solo se comparten si las marcas. '
                            'Puedes dejarlas sin marcar:',
                            style: theme.textTheme.bodyMedium,
                          ),
                          for (final section in SharedSection.optionalSections)
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              value: _optional.contains(section),
                              onChanged: locked
                                  ? null
                                  : (value) => setState(() {
                                      if (value ?? false) {
                                        _optional.add(section);
                                      } else {
                                        _optional.remove(section);
                                      }
                                    }),
                              title: Text('Compartir ${section.label}'),
                            ),
                          if (_fieldErrors[AffiliationField.sections]
                              case final error?)
                            _errorText(theme, error),
                          const SizedBox(height: 8),
                          Text(
                            sharedRecordText,
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            noAutomaticVetAccessText,
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            birthsWhileAffiliatedText,
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 24),
                          const SectionHeading('Condiciones de afiliación'),
                          const SizedBox(height: 8),
                          if (termsVersion == null)
                            const StatusPanel(
                              kind: StatusKind.warning,
                              title: termsNotConfiguredTitle,
                              message: termsNotConfiguredMessage,
                            )
                          else ...[
                            Text(
                              'Versión de las condiciones: $termsVersion',
                              style: theme.textTheme.bodyLarge,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Esta pantalla resume lo que OviApp aplica al '
                              'afiliar un rancho. La aplicación todavía no '
                              'incluye el texto formal de las condiciones.',
                              style: theme.textTheme.bodyMedium,
                            ),
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              value: _accepted,
                              onChanged: locked
                                  ? null
                                  : (value) => setState(
                                      () => _accepted = value ?? false,
                                    ),
                              title: Text(
                                'Acepto las condiciones de afiliación '
                                '(versión $termsVersion)',
                              ),
                            ),
                            if (_fieldErrors[AffiliationField.termsAccepted] ??
                                    _fieldErrors[AffiliationField.termsVersion]
                                case final error?)
                              _errorText(theme, error),
                          ],
                          const SizedBox(height: 24),
                          const SectionHeading('Antes de enviar'),
                          const SizedBox(height: 8),
                          Semantics(
                            container: true,
                            child: Text(
                              selected == null
                                  ? 'Todavía no eliges la asociación.'
                                  : 'Vas a pedir la afiliación de '
                                        '${widget.ranch.name} a '
                                        '${selected.name} y a compartir: '
                                        '${shared.map((s) => s.label).join('; ')}.',
                              style: theme.textTheme.bodyLarge,
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (_submitting)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: LoadingView(
                                label: 'Enviando la solicitud de afiliación',
                              ),
                            )
                          else
                            FilledButton.icon(
                              onPressed: termsVersion == null ? null : _submit,
                              icon: const Icon(Icons.send_outlined),
                              label: const Text(submitAffiliationRequestAction),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _directory(ThemeData theme, {required bool locked}) {
    final colors = theme.colorScheme;
    final failure = _directoryFailure;
    return [
      TextField(
        controller: _search,
        enabled: !locked,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _applySearch(),
        decoration: InputDecoration(
          labelText: 'Buscar asociación por nombre',
          errorText: _searchError,
          errorMaxLines: 3,
          border: const OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: locked || _directoryLoading ? null : _applySearch,
        icon: const Icon(Icons.search),
        label: const Text('Buscar'),
      ),
      const SizedBox(height: 12),
      if (_fieldErrors[AffiliationField.association] case final error?)
        _errorText(theme, error),
      if (_associations.isNotEmpty)
        Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(12),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (index, association) in _associations.indexed) ...[
                if (index > 0) const Divider(height: 1),
                _AssociationTile(
                  association: association,
                  selected: association.id == _selected?.id,
                  alreadyPending: widget.pendingAssociationIds.contains(
                    association.id,
                  ),
                  onTap: locked
                      ? null
                      : () => setState(() {
                          _selected = association;
                          _fieldErrors = {
                            for (final MapEntry(:key, :value)
                                in _fieldErrors.entries)
                              if (key != AffiliationField.association)
                                key: value,
                          };
                        }),
                ),
              ],
            ],
          ),
        ),
      if (_directoryLoading)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: LoadingView(label: 'Consultando las asociaciones'),
        )
      else if (failure != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: StatusPanel(
            kind: StatusKind.error,
            title: failure.message.title,
            message:
                '${failure.message.action} Sin la lista de asociaciones no '
                'se puede elegir a cuál enviar la solicitud.',
            supportReference: failure.supportReference,
            actionLabel: 'Reintentar',
            actionIcon: Icons.refresh,
            onAction: () => _loadDirectory(reset: _associations.isEmpty),
          ),
        )
      else if (_associations.isEmpty)
        StatusPanel(
          kind: StatusKind.empty,
          title: _directoryFilter == null
              ? 'No hay asociaciones disponibles.'
              : 'Ninguna asociación coincide con la búsqueda.',
          message: _directoryFilter == null
              ? 'Cuando haya asociaciones registradas en OviApp, aparecerán '
                    'aquí.'
              : 'Revisa el nombre o borra la búsqueda para ver todas.',
        )
      else if (_directoryHasNext)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: OutlinedButton.icon(
            onPressed: locked ? null : () => _loadDirectory(reset: false),
            icon: const Icon(Icons.expand_more),
            label: const Text('Ver más asociaciones'),
          ),
        ),
    ];
  }

  static Widget _errorText(ThemeData theme, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline,
            size: 20,
            color: theme.colorScheme.error,
            semanticLabel: 'Error',
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _AssociationTile extends StatelessWidget {
  const _AssociationTile({
    required this.association,
    required this.selected,
    required this.alreadyPending,
    required this.onTap,
  });

  final AssociationSummary association;
  final bool selected;

  /// El rancho ya tiene una solicitud pendiente con esta asociación: no se
  /// puede enviar otra (el servidor la rechazaría con un conflicto).
  final bool alreadyPending;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      selected: selected,
      enabled: !alreadyPending && onTap != null,
      minTileHeight: 56,
      minVerticalPadding: 10,
      selectedTileColor: colors.primaryContainer,
      selectedColor: colors.onPrimaryContainer,
      leading: ExcludeSemantics(
        child: Icon(
          selected ? Icons.check_circle : Icons.radio_button_unchecked,
          color: selected ? colors.primary : colors.onSurfaceVariant,
        ),
      ),
      title: Text(
        association.name,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: alreadyPending
          ? const Text('Ya hay una solicitud pendiente con esta asociación')
          : selected
          ? const Text('Asociación elegida')
          : null,
      onTap: alreadyPending ? null : onTap,
    );
  }
}
