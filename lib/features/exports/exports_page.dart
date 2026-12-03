import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../storage/local_store_controller.dart';
import 'export_models.dart';
import 'export_scope.dart';
import 'export_service.dart';
import 'export_share.dart';

class ExportsPage extends StatefulWidget {
  const ExportsPage({
    super.key,
    this.sharePort,
    this.now,
    this.createOffline,
    this.createOnline,
  });
  final ExportSharePort? sharePort;
  final DateTime Function()? now;
  final Future<GeneratedExport> Function()? createOffline;
  final Future<GeneratedExport> Function()? createOnline;
  @override
  State<ExportsPage> createState() => _ExportsPageState();
}

class _ExportsPageState extends State<ExportsPage> {
  GeneratedExport? _file;
  String? _message;
  bool _sharing = false;
  bool _preparing = false;
  ActiveSession? _fileSession;

  Future<void> _prepare(
    SessionController controller,
    ActiveSession session,
    Future<GeneratedExport> Function() generate,
    String failureMessage,
  ) async {
    setState(() {
      _preparing = true;
      _file = null;
      _message = null;
    });
    try {
      final file = await generate();
      if (!mounted || !identical(controller.state, session)) return;
      setState(() {
        _file = file;
        _fileSession = session;
      });
    } on Exception catch (error) {
      if (!mounted || !identical(controller.state, session)) return;
      setState(() {
        _message = error is ExportNotAllowed ? error.message : failureMessage;
      });
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = SessionScope.of(context);
    final session = controller.state;
    if (session is! ActiveSession || session.activeRanch == null) {
      return const Scaffold(
        body: Center(child: Text('Selecciona un rancho activo para exportar.')),
      );
    }
    final ranch = session.activeRanch!;
    final permissions = session.effectivePermissions;
    final store = LocalStoreScope.maybeOf(context)?.store;
    final service = ExportServiceScope.maybeOf(context);
    final online = ExportServiceScope.maybeOnlineOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Compartir datos')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            ranch.name,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          const Text(
            'Prepara un archivo de los datos que puedes consultar.',
          ),
          const SizedBox(height: 16),
          const Text('Con conexión'),
          const SizedBox(height: 6),
          FilledButton.icon(
            key: const Key('create-online-export'),
            onPressed:
                _preparing ||
                    !canExportData(permissions) ||
                    (online == null && widget.createOnline == null)
                ? null
                : () => _prepare(
                    controller,
                    session,
                    widget.createOnline ??
                        () => online!.export(
                          ranchId: ranch.id,
                          ranchName: ranch.name,
                          permissions: permissions,
                          cutAt: (widget.now ?? DateTime.now)(),
                        ),
                    'No se pudo preparar el archivo. Comprueba tu conexión y vuelve a intentar.',
                  ),
            icon: const Icon(Icons.cloud_download_outlined),
            label: const Text('Preparar archivo'),
          ),
          const SizedBox(height: 14),
          const Divider(),
          const SizedBox(height: 12),
          const Text('Desde este teléfono'),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            key: const Key('create-offline-export'),
            onPressed:
                _preparing ||
                    !canExportData(permissions) ||
                    (widget.createOffline == null &&
                        (store == null || service == null))
                ? null
                : () => _prepare(
                    controller,
                    session,
                    widget.createOffline ??
                        () async => service!.createOffline(
                          activeRanchId: ranch.id,
                          ranchName: ranch.name,
                          activePermissions: permissions,
                          package: await store!.downloads.activePackage(
                            ranch.id,
                          ),
                          records: await store.downloads.activeRecords(
                            ranch.id,
                          ),
                          now: (widget.now ?? DateTime.now)(),
                        ),
                    'No se pudo preparar la copia local. Revisa la descarga de este rancho y vuelve a intentar.',
                  ),
            icon: const Icon(Icons.phone_android),
            label: const Text('Preparar desde una copia guardada'),
          ),
          if (_preparing) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(semanticsLabel: 'Preparando archivo'),
          ],
          if (_message != null) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(_message!, key: const Key('export-message')),
            ),
          ],
          if (identical(_fileSession, session) && canExportData(permissions))
            if (_file case final file?) ...[
              const SizedBox(height: 20),
              Text(
                file.copyLabel,
                key: const Key('export-copy-label'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                'Datos al ${MaterialLocalizations.of(context).formatMediumDate(file.cutAt.toLocal())}',
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const Key('share-export'),
                onPressed: _sharing
                    ? null
                    : () async {
                        if (!identical(controller.state, session)) return;
                        setState(() => _sharing = true);
                        try {
                          await (widget.sharePort ?? NativeExportShare()).share(
                            file,
                          );
                          if (mounted && identical(controller.state, session)) {
                            setState(
                              () => _message =
                                  'Se abrió el menú para compartir el archivo.',
                            );
                          }
                        } on Exception {
                          if (mounted && identical(controller.state, session)) {
                            setState(
                              () => _message = 'No se pudo abrir el menú para compartir. Vuelve a intentar.',
                            );
                          }
                        } finally {
                          if (mounted) {
                            setState(() => _sharing = false);
                          }
                        }
                      },
                icon: const Icon(Icons.share),
                label: const Text('Compartir archivo'),
              ),
            ],
        ],
      ),
    );
  }
}
