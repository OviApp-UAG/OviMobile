import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../storage/download_repository.dart';
import '../../storage/local_store_controller.dart';
import '../../storage/local_store_failure.dart';
import '../../ui/status_views.dart';
import 'storage_budget.dart';

/// A read from the currently authorized store, captured before awaiting I/O.
typedef DownloadReadScope = ({
  Object identity,
  String ranchId,
  String ranchName,
  Future<DownloadPackage?> Function() read,
});

typedef FreeSpaceReader = Future<int?> Function();

/// Entry for an authenticated host. Registration in production navigation is
/// separate from inspecting an already authorized local copy.
class ProtectedDownloadStoragePage extends StatelessWidget {
  const ProtectedDownloadStoragePage({super.key, this.readFreeSpace});

  final FreeSpaceReader? readFreeSpace;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final stores = LocalStoreScope.maybeOf(context);
    if (stores == null) return const DownloadStoragePanel();
    return DownloadStoragePanel(
      accessChanges: Listenable.merge([session, stores]),
      readScope: () {
        final state = session.state;
        final store = stores.store;
        if (state is! ActiveSession || store?.accountId != state.account.id) {
          return null;
        }
        final ranch = state.activeRanch;
        if (ranch == null) return null;
        return (
          identity: (state, store),
          ranchId: ranch.id,
          ranchName: ranch.name,
          read: () => store!.downloads.activePackage(ranch.id),
        );
      },
      readFreeSpace: readFreeSpace,
    );
  }
}

class DownloadStoragePanel extends StatefulWidget {
  const DownloadStoragePanel({
    super.key,
    this.accessChanges,
    this.readScope,
    this.readFreeSpace,
    this.records = const ByteSize.unknown(),
    this.photos = const ByteSize.unknown(),
    this.temporary = const ByteSize.unknown(),
    this.now,
  });

  final Listenable? accessChanges;
  final DownloadReadScope? Function()? readScope;
  final FreeSpaceReader? readFreeSpace;
  final ByteSize records;
  final ByteSize photos;
  final ByteSize temporary;
  final DateTime Function()? now;

  @override
  State<DownloadStoragePanel> createState() => _DownloadStoragePanelState();
}

class _DownloadStoragePanelState extends State<DownloadStoragePanel>
    with WidgetsBindingObserver {
  int _generation = 0;
  bool _loading = false;
  bool _failed = false;
  DownloadReadScope? _scope;
  DownloadPackage? _package;
  Timer? _expiry;
  ByteSize _free = const ByteSize.unknown();

  final _elapsed = Stopwatch()..start();
  DateTime? _clockAnchor;
  Duration _anchorElapsed = Duration.zero;

  DateTime get _now {
    final wall = (widget.now ?? DateTime.now)();
    final elapsed = _elapsed.elapsed;
    final floor = _clockAnchor?.add(elapsed - _anchorElapsed);
    if (floor != null && floor.isAfter(wall)) return floor;
    _clockAnchor = wall;
    _anchorElapsed = elapsed;
    return wall;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.accessChanges?.addListener(_refresh);
    _refresh();
  }

  @override
  void didUpdateWidget(covariant DownloadStoragePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessChanges != widget.accessChanges) {
      oldWidget.accessChanges?.removeListener(_refresh);
      widget.accessChanges?.addListener(_refresh);
    }
    if (oldWidget.accessChanges != widget.accessChanges ||
        oldWidget.readScope != widget.readScope ||
        oldWidget.readFreeSpace != widget.readFreeSpace) {
      _refresh();
    }
  }

  bool _matches(DownloadReadScope scope) {
    final current = widget.readScope?.call();
    return current?.identity == scope.identity &&
        current?.ranchId == scope.ranchId;
  }

  void _refresh() {
    final generation = ++_generation;
    final scope = widget.readScope?.call();
    _expiry?.cancel();
    setState(() {
      _scope = scope;
      _loading = scope != null;
      _package = null;
      _failed = false;
      _free = const ByteSize.unknown();
    });
    if (scope != null) unawaited(_read(scope, generation));
  }

  bool _current(DownloadReadScope scope, int generation) =>
      mounted && generation == _generation && _matches(scope);

  Future<void> _read(
    DownloadReadScope scope,
    int generation, {
    ByteSize? measured,
  }) async {
    try {
      final package = await scope.read();
      if (!_current(scope, generation)) return;

      final expires = package?.offlineExpiresAt;
      final remaining = expires?.difference(_now);
      final visible =
          package?.ranchId == scope.ranchId &&
          package?.status == DownloadStatus.active &&
          remaining != null &&
          remaining > Duration.zero;

      setState(() {
        _package = visible ? package : null;
        if (measured != null) _free = measured;
        _loading = false;
      });
      if (visible) {
        _expiry = Timer(remaining, () {
          if (_current(scope, generation)) setState(() => _package = null);
        });
      }
      if (measured == null && widget.readFreeSpace != null) {
        unawaited(_readMeasurement(scope, generation));
      }
    } on LocalAccessDenied {
      if (_current(scope, generation)) {
        setState(() {
          _scope = null;
          _loading = false;
        });
      }
    } on Exception {
      if (_current(scope, generation)) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _readMeasurement(DownloadReadScope scope, int generation) async {
    final measured = await _measure();
    if (!_current(scope, generation)) return;
    // The store has no package change signal. Re-read before using the probe
    // result, since the package could have changed while the probe waited.
    _expiry?.cancel();
    setState(() {
      _package = null;
      _loading = true;
    });
    await _read(scope, generation, measured: measured);
  }

  Future<ByteSize> _measure() async {
    try {
      final bytes = await widget.readFreeSpace?.call();
      return bytes == null
          ? const ByteSize.unknown()
          : ByteSize.measured(bytes);
    } on RangeError {
      return const ByteSize.unknown();
    } on Exception {
      return const ByteSize.unknown();
    }
  }

  @override
  void dispose() {
    ++_generation;
    WidgetsBinding.instance.removeObserver(this);
    _expiry?.cancel();
    widget.accessChanges?.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    return Scaffold(
      appBar: AppBar(title: const Text('Descargas y almacenamiento')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (scope == null || !_matches(scope))
            const StatusPanel(
              kind: StatusKind.info,
              title: 'Consulta sin acceso vigente',
              message: 'Conéctate para comprobar tu acceso al rancho.',
            )
          else if (_loading)
            const LoadingView(label: 'Consultando descargas')
          else if (_failed)
            StatusPanel(
              kind: StatusKind.error,
              title: 'No se pudieron consultar las descargas',
              message: 'Vuelve a intentar la consulta.',
              actionLabel: 'Reintentar',
              onAction: _refresh,
            )
          else ...[
            SectionHeading(scope.ranchName),
            const SizedBox(height: 8),
            if (_package case final package?
                when package.offlineExpiresAt!.isAfter(_now))
              Card(
                child: ListTile(
                  title: Text('Paquete ${package.downloadId}'),
                  subtitle: Text(
                    'Copia activa\n'
                    'Actualización: ${_date(context, package.asOf)}\n'
                    'Vigente hasta: ${_date(context, package.offlineExpiresAt!)}\n'
                    'Cobertura y tamaño sin metadatos verificables.',
                  ),
                ),
              )
            else
              const StatusPanel(
                kind: StatusKind.empty,
                title: 'Sin copias activas disponibles',
                message: 'Conéctate para comprobar las descargas disponibles.',
              ),
            const SizedBox(height: 16),
            _spacePanel(),
          ],
        ],
      ),
    );
  }

  String _date(BuildContext context, DateTime instant) {
    final local = instant.toLocal();
    final format = MaterialLocalizations.of(context);
    return '${format.formatShortDate(local)} '
        '${format.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  Widget _spacePanel() {
    final ByteSize additional;
    final StorageCapacity capacity;
    try {
      final budget = StorageBudget(
        activeCopy: const ByteSize.unknown(),
        records: widget.records,
        photos: widget.photos,
        temporary: widget.temporary,
        freeSpace: _free,
      );
      additional = budget.additional;
      capacity = budget.capacity;
    } on RangeError {
      return const StatusPanel(
        kind: StatusKind.warning,
        title: 'Tamaño fuera de rango',
        message: 'Comprueba el tamaño de la selección antes de continuar.',
      );
    }
    final free = _free.bytes;
    final required = additional.bytes;
    return StatusPanel(
      kind: capacity == StorageCapacity.insufficient
          ? StatusKind.warning
          : StatusKind.info,
      title: switch (capacity) {
        StorageCapacity.insufficient => 'Espacio insuficiente',
        StorageCapacity.sufficient => 'Espacio suficiente para el presupuesto',
        StorageCapacity.unknown => 'Capacidad sin confirmar',
      },
      message: [
        free == null
            ? 'Espacio libre sin medición.'
            : 'Espacio libre medido: $free bytes.',
        if (required != null)
          'Espacio adicional ${additional.evidence == SizeEvidence.estimated ? 'estimado' : 'medido'}: $required bytes.'
        else
          'Tamaño adicional desconocido.',
        'Conéctate o revisa tus descargas existentes para administrar espacio.',
      ].join('\n'),
    );
  }
}
