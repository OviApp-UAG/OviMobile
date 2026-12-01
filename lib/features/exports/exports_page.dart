import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../storage/local_store_controller.dart';
import 'export_models.dart';
import 'export_scope.dart';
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

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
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
      appBar: AppBar(title: const Text('Exportación')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('Rancho: ${ranch.name}'),
          const SizedBox(height: 8),
          const Text(
            'La exportación incluye solo datos y campos permitidos por tus permisos actuales.',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('create-online-export'),
            onPressed:
                !permissions.contains('data.export') ||
                    (online == null && widget.createOnline == null)
                ? null
                : () async {
                    try {
                      final file = widget.createOnline != null
                          ? await widget.createOnline!()
                          : await online!.export(
                              ranchId: ranch.id,
                              ranchName: ranch.name,
                              permissions: permissions,
                              cutAt: (widget.now ?? DateTime.now)(),
                            );
                      if (mounted) {
                        setState(() {
                          _file = file;
                          _message = null;
                        });
                      }
                    } on Exception catch (error) {
                      if (mounted) {
                        setState(() {
                          _file = null;
                          _message = error.toString();
                        });
                      }
                    }
                  },
            icon: const Icon(Icons.cloud_download_outlined),
            label: const Text('Preparar exportación en línea'),
          ),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            key: const Key('create-offline-export'),
            onPressed:
                !permissions.contains('data.export') ||
                    (widget.createOffline == null &&
                        (store == null || service == null))
                ? null
                : () async {
                    try {
                      final file = widget.createOffline != null
                          ? await widget.createOffline!()
                          : service!.createOffline(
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
                            );
                      if (mounted) {
                        setState(() {
                          _file = file;
                          _message = null;
                        });
                      }
                    } on Exception catch (error) {
                      if (mounted) {
                        setState(() {
                          _file = null;
                          _message = error.toString();
                        });
                      }
                    }
                  },
            icon: const Icon(Icons.phone_android),
            label: const Text('Crear copia desde descarga local autorizada'),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(_message!, key: const Key('export-message')),
          ],
          if (_file case final file?) ...[
            const SizedBox(height: 20),
            Text(
              file.copyLabel,
              key: const Key('export-copy-label'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('Fecha de corte: ${file.cutAt.toLocal().toIso8601String()}'),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('share-export'),
              onPressed: _sharing
                  ? null
                  : () async {
                      setState(() => _sharing = true);
                      try {
                        await (widget.sharePort ?? NativeExportShare()).share(
                          file,
                        );
                        if (mounted) {
                          setState(
                            () => _message =
                                'Se abrió el menú para compartir el archivo.',
                          );
                        }
                      } on Exception catch (error) {
                        if (mounted) {
                          setState(
                            () => _message = 'No se pudo compartir: $error',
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
