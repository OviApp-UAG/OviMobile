import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../ui/status_views.dart';
import 'session_exit_controller.dart';
import 'session_exit_frame.dart';
import 'session_exit_ports.dart';
import 'session_exit_texts.dart';

/// Entrada de «Cuenta y rancho» hacia el cierre de sesión.
///
/// Sin el módulo en el árbol no ocupa espacio.
class SignOutEntry extends StatelessWidget {
  const SignOutEntry({super.key});

  @override
  Widget build(BuildContext context) {
    if (SessionExitScope.maybeOf(context) == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute<void>(builder: (_) => const SignOutPage()),
          ),
          icon: const Icon(Icons.logout),
          label: const Text(signOutEntryLabel),
        ),
      ),
    );
  }
}

enum _CopyStep { idle, confirming, working }

/// Antes de cerrar sesión: cuántos pendientes hay, qué pasa con ellos y qué
/// se pierde si el teléfono se pierde o la aplicación se desinstala.
///
/// Tener pendientes no impide cerrar. No muestra la cuenta, el rancho ni el
/// contenido de ninguna captura.
///
/// Con [onCancel] se dibuja sin navegador (sobre una pantalla sin acceso);
/// sin él es una ruta normal dentro del área protegida.
class SignOutPage extends StatefulWidget {
  const SignOutPage({super.key, this.onCancel});

  final VoidCallback? onCancel;

  @override
  State<SignOutPage> createState() => _SignOutPageState();
}

class _SignOutPageState extends State<SignOutPage> {
  SessionExitController? _controller;
  ExitReview? _review;
  bool _counting = true;
  _CopyStep _copyStep = _CopyStep.idle;
  String? _copyResult;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = SessionExitScope.of(context);
    if (!identical(controller, _controller)) {
      _controller = controller;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final review = await _controller!.review();
    if (!mounted) return;
    setState(() {
      _review = review;
      _counting = false;
    });
  }

  Future<void> _removeCopy() async {
    setState(() => _copyStep = _CopyStep.working);
    final removed = await _controller!.removeConsultCopy();
    if (!mounted) return;
    setState(() {
      _copyStep = _CopyStep.idle;
      _copyResult = consultCopyResultText(removed);
      _counting = true;
    });
    await _load();
  }

  void _cancel() {
    final onCancel = widget.onCancel;
    if (onCancel != null) {
      onCancel();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller!;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final closing = controller.isClosing;
        final review = _review;
        return Scaffold(
          appBar: AppBar(
            title: const Text(signOutTitle),
            // Sin navegador no hay a dónde volver: se usa «Seguir en mi
            // cuenta».
            automaticallyImplyLeading: widget.onCancel == null,
          ),
          // Los botones quedan fijos: se puede confirmar o cancelar sin
          // desplazar todo el texto, también con letra grande.
          bottomNavigationBar: Material(
            elevation: 3,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (closing) ...[
                      const LoadingView(label: signOutProgressLabel),
                      const SizedBox(height: 8),
                    ],
                    FilledButton.icon(
                      // Reglas 2.5: primero se indica cuántos hay. Contar
                      // tiene límite de tiempo, así que no impide cerrar.
                      onPressed:
                          closing || _counting || _copyStep == _CopyStep.working
                          ? null
                          : controller.signOut,
                      icon: const Icon(Icons.logout),
                      label: const Text(signOutConfirmLabel),
                    ),
                    TextButton(
                      onPressed: closing ? null : _cancel,
                      child: const Text(signOutCancelLabel),
                    ),
                  ],
                ),
              ),
            ),
          ),
          body: SafeArea(
            bottom: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                  children: [
                    const SectionHeading(signOutPendingHeading),
                    const SizedBox(height: 8),
                    if (_counting)
                      const LoadingView(label: signOutCountingLabel)
                    else
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          pendingWorkSummary((review ?? _unknown).work),
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    const SizedBox(height: 12),
                    Text(signOutKeptText, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 16),
                    const StatusPanel(
                      kind: StatusKind.warning,
                      title: lossWarningTitle,
                      message: lossWarningText,
                    ),
                    const SizedBox(height: 20),
                    const SectionHeading(consultCopyHeading),
                    const SizedBox(height: 8),
                    Text(consultCopyText, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 8),
                    ..._copyControls(theme, review, closing),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  static const _unknown = ExitReview(
    work: PendingWork.unknown(),
    consultCopyAvailable: false,
  );

  List<Widget> _copyControls(
    ThemeData theme,
    ExitReview? review,
    bool closing,
  ) {
    final result = _copyResult;
    final available = review?.consultCopyAvailable ?? false;
    return [
      if (result != null) ...[
        Semantics(
          liveRegion: true,
          child: Text(result, style: theme.textTheme.bodyMedium),
        ),
        const SizedBox(height: 8),
      ],
      if (_copyStep == _CopyStep.working)
        const LoadingView(label: consultCopyRemoveLabel)
      else if (!available)
        if (result == null)
          Text(consultCopyUnavailableText, style: theme.textTheme.bodyMedium)
        else
          const SizedBox.shrink()
      else if (_copyStep == _CopyStep.confirming) ...[
        Text(consultCopyConfirmText, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: closing ? null : _removeCopy,
              child: const Text(consultCopyConfirmLabel),
            ),
            TextButton(
              onPressed: () => setState(() => _copyStep = _CopyStep.idle),
              child: const Text(consultCopyKeepLabel),
            ),
          ],
        ),
      ] else
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            onPressed: closing
                ? null
                : () => setState(() {
                    _copyStep = _CopyStep.confirming;
                    _copyResult = null;
                  }),
            child: const Text(consultCopyRemoveLabel),
          ),
        ),
    ];
  }
}
