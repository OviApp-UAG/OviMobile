/// Formulario «Solicitar la baja» de una afiliación activa
/// (`POST R/affiliations/{id}/withdraw/`).
///
/// REGLAS_DE_NEGOCIO 2.4: la baja «se registra inmediatamente, detiene
/// nuevas comparticiones opcionales» y «se hace efectiva al confirmarla el
/// técnico/administrador o, si no responde, a los 5 días hábiles».
library;

import 'package:material_ui/material_ui.dart';

import '../navigation/context_bar.dart';
import '../session/session_controller.dart';
import '../session/session_models.dart';
import '../ui/status_views.dart';
import 'affiliation_models.dart';
import 'affiliation_scope.dart';
import 'affiliation_service.dart';
import 'affiliation_texts.dart';
import 'pending_affiliation_writes.dart';

/// Etiqueta del botón que envía la solicitud de baja.
const String submitWithdrawalAction = 'Enviar solicitud de baja';

/// Etiqueta del botón que confirma el envío en el diálogo.
const String confirmWithdrawalAction = 'Sí, solicitar la baja';

/// Pide la baja de [affiliation], la afiliación activa del rancho [ranch].
///
/// Al cerrarse devuelve el resultado de la escritura, o `null` si la persona
/// salió sin enviar. Un rechazo de los datos (400) se corrige aquí mismo; los
/// demás resultados los muestra la pantalla de afiliación.
class WithdrawAffiliationPage extends StatefulWidget {
  const WithdrawAffiliationPage({
    super.key,
    required this.service,
    required this.writes,
    required this.accountId,
    required this.ranch,
    required this.affiliation,
    required this.associationName,
  });

  final AffiliationService service;
  final PendingAffiliationWrites writes;
  final String accountId;
  final Ranch ranch;

  /// Afiliación tal como la vio la persona; su versión viaja como
  /// `base_version`.
  final AffiliationRecord affiliation;
  final String associationName;

  @override
  State<WithdrawAffiliationPage> createState() =>
      _WithdrawAffiliationPageState();
}

class _WithdrawAffiliationPageState extends State<WithdrawAffiliationPage> {
  final TextEditingController _reason = TextEditingController();
  final ScrollController _scroll = ScrollController();
  bool _submitting = false;

  /// El diálogo de confirmación está abierto: un segundo toque no abre otro.
  bool _confirming = false;
  String? _reasonError;
  ({String title, String message})? _notice;

  @override
  void dispose() {
    _reason.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _sessionMatches {
    final state = SessionScope.of(context).state;
    return state is ActiveSession &&
        state.account.id == widget.accountId &&
        state.activeRanch?.id == widget.ranch.id &&
        state.effectivePermissions.contains(affiliationWithdrawalGrant);
  }

  Future<void> _submit() async {
    if (_submitting || _confirming) {
      return;
    }
    final reason = _reason.text.trim();
    final problem = validateReason(reason);
    if (problem != null) {
      setState(() {
        _reasonError = problem;
        _notice = null;
      });
      return;
    }
    setState(() => _reasonError = null);
    _confirming = true;
    final bool? confirmed;
    try {
      confirmed = await _confirm();
    } finally {
      _confirming = false;
    }
    if (confirmed != true || !mounted) {
      return;
    }
    await _send(reason);
  }

  Future<bool?> _confirm() => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('¿Solicitar la baja de ${widget.associationName}?'),
      content: const SingleChildScrollView(
        child: Text(
          'La solicitud se registra de inmediato y no se puede cancelar '
          'desde la aplicación. La afiliación termina cuando la asociación '
          'la confirme o, a más tardar, a los 5 días hábiles.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('No, regresar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text(confirmWithdrawalAction),
        ),
      ],
    ),
  );

  Future<void> _send(String reason) async {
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
      _notice = null;
    });
    final AffiliationWriteResult result;
    try {
      result = await writes.start(
        widget.service,
        accountId: widget.accountId,
        ranchId: widget.ranch.id,
        draft: WithdrawalDraft(
          affiliationId: widget.affiliation.id,
          baseVersion: widget.affiliation.version,
          reason: reason,
          associationName: widget.associationName,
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
          _reasonError = fieldMessages[AffiliationField.reason];
          _notice = (
            title: 'El servidor rechazó la solicitud. No se registró nada.',
            message: summary.isEmpty
                ? 'Revisa el motivo e intenta de nuevo.'
                : summary,
          );
        });
        _scrollToTop();
      case AffiliationWriteFailed(
        kind: AffiliationFailureKind.notSent,
        :final message,
      ):
        setState(() {
          _submitting = false;
          _notice = (title: message.title, message: message.action);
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
    final notice = _notice;
    final optionalShared = [
      for (final code in widget.affiliation.sharedSections)
        if (SharedSection.fromCode(code)?.optional ?? false)
          sharedSectionLabel(code),
    ];

    return PopScope<Object?>(
      // Con el envío en curso no se sale: su resultado se muestra aquí o en
      // la pantalla de afiliación.
      canPop: !_submitting,
      child: Scaffold(
        appBar: AppBar(title: const Text(requestWithdrawalAction)),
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
                              kind: StatusKind.error,
                              title: notice.title,
                              message: notice.message,
                              liveRegion: true,
                            ),
                            const SizedBox(height: 16),
                          ],
                          Text(
                            'Vas a pedir que ${widget.ranch.name} deje de '
                            'estar afiliado a ${widget.associationName}.',
                            style: theme.textTheme.bodyLarge,
                          ),
                          const SizedBox(height: 24),
                          const SectionHeading('Qué pasa al pedir la baja'),
                          const SizedBox(height: 8),
                          Text(
                            withdrawalProcessText,
                            style: theme.textTheme.bodyMedium,
                          ),
                          if (optionalShared.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Dejará de compartirse desde que se registre: '
                              '${optionalShared.join('; ')}.',
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                          const SizedBox(height: 8),
                          Text(
                            'Mientras la salida no surta efecto, la '
                            'afiliación sigue vigente y la asociación '
                            'conserva el expediente institucional.',
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 24),
                          const SectionHeading('Qué cambia al salir'),
                          const SizedBox(height: 8),
                          Text(
                            archiveAfterLeavingText,
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            birthsAfterLeavingText,
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 24),
                          const SectionHeading('Motivo de la baja'),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _reason,
                            enabled: !_submitting,
                            minLines: 3,
                            maxLines: 8,
                            maxLength: ReasonLimits.max,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: InputDecoration(
                              labelText: 'Motivo',
                              helperText:
                                  'De ${ReasonLimits.min} a ${ReasonLimits.max} '
                                  'caracteres. Lo verá la asociación.',
                              helperMaxLines: 3,
                              errorText: _reasonError,
                              errorMaxLines: 4,
                              border: const OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (_submitting)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: LoadingView(
                                label: 'Enviando la solicitud de baja',
                              ),
                            )
                          else
                            FilledButton.icon(
                              onPressed: _submit,
                              icon: const Icon(Icons.logout),
                              label: const Text(submitWithdrawalAction),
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
}
