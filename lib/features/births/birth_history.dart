import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../ui/status_views.dart';
import '../animals/animal_display.dart';
import '../animals/animal_fields.dart';
import '../animals/animal_service.dart';

typedef BirthHistoryRecord = ({
  CalendarDate date,
  String state,
  int live,
  int stillborn,
  List<({String id, String folio})> offspring,
});

class BirthHistoryPage extends StatefulWidget {
  const BirthHistoryPage({
    super.key,
    required this.api,
    required this.ranchId,
    required this.motherId,
    required this.motherFolio,
    required this.isCurrent,
    required this.openChild,
  });

  final ApiClient api;
  final String ranchId;
  final String motherId;
  final String motherFolio;
  final bool Function() isCurrent;
  final void Function(BuildContext context, String childId) openChild;

  @override
  State<BirthHistoryPage> createState() => _BirthHistoryPageState();
}

class _BirthHistoryPageState extends State<BirthHistoryPage> {
  List<BirthHistoryRecord>? _rows;
  AnimalPagination? _pagination;
  bool _loading = true;
  bool _failed = false;
  int _page = 1;

  @override
  void initState() {
    super.initState();
    unawaited(_load(1));
  }

  Future<void> _load(int page) async {
    setState(() {
      _loading = true;
      _failed = false;
      _page = page;
    });
    bool current() => mounted && widget.isCurrent();
    try {
      final client = await widget.api.forDelivery(current);
      final reply = await client?.get(
        'ranches/${widget.ranchId}/births/?madre_id=${widget.motherId}&ordering=-fecha_efectiva&page=$page',
        canSend: current,
      );
      if (!current()) return;
      final pageData = reply is ApiSuccess
          ? AnimalPagination.tryParse(reply.meta['pagination'])
          : null;
      final data = reply is ApiSuccess ? reply.data : null;
      if (pageData == null || pageData.page != page || data is! List) {
        setState(() => _failed = true);
        return;
      }
      final rows = data.map(_parse).toList();
      if (rows.any((row) => row == null)) {
        setState(() => _failed = true);
        return;
      }
      setState(() {
        _rows = rows.whereType<BirthHistoryRecord>().toList();
        _pagination = pageData;
      });
    } on http.ClientException {
      if (current()) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  BirthHistoryRecord? _parse(Object? value) {
    if (value is! Map<String, Object?> ||
        value['madre_id'] != widget.motherId) {
      return null;
    }
    final date = CalendarDate.tryParse(value['fecha_efectiva']);
    final state = switch (value['status']) {
      'CONFIRMED' => 'Confirmado',
      'UNDER_REVIEW' => 'En revisión',
      'ANNULLED' => 'Anulado',
      _ => null,
    };
    final live = value['nacidos_vivos'];
    final stillborn = value['mortinatos'];
    if (date == null ||
        state == null ||
        live is! int ||
        live < 0 ||
        stillborn is! int ||
        stillborn < 0) {
      return null;
    }
    final children = value['crias'];
    return (
      date: date,
      state: state,
      live: live,
      stillborn: stillborn,
      offspring: [
        if (children is List)
          for (final child in children.whereType<Map<String, Object?>>())
            if (child case {'id': final String id, 'folio': final String folio})
              (id: id, folio: folio),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final paging = _pagination;
    return Scaffold(
      appBar: AppBar(title: const Text('Historial de partos')),
      body: _loading
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: LoadingView(label: 'Consultando los partos…'),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SectionHeading('Madre · Folio ${widget.motherFolio}', large: true),
                const SizedBox(height: 16),
                if (_failed)
                  StatusPanel(
                    kind: StatusKind.info,
                    title: 'No se pudo consultar el historial',
                    message: 'Revisa la conexión y tus permisos del rancho.',
                    actionLabel: 'Reintentar',
                    onAction: () => _load(_page),
                  )
                else if (_rows?.isEmpty == true)
                  const StatusPanel(
                    kind: StatusKind.empty,
                    title: 'Sin partos registrados',
                    message: 'Aquí aparecerán los partos de este ovino.',
                  )
                else if (widget.isCurrent()) ...[
                  for (final row in _rows ?? const <BirthHistoryRecord>[]) ...[
                    const Divider(height: 16),
                    SectionHeading(formatCalendarDate(row.date)),
                    const SizedBox(height: 4),
                    Text(row.state),
                    Text(
                      '${row.live} nacidas vivas · ${row.stillborn} sin vida',
                    ),
                    for (final child in row.offspring)
                      ListTile(
                        title: Text('Folio ${child.folio}'),
                        contentPadding: EdgeInsets.zero,
                        minTileHeight: 56,
                        leading: const ExcludeSemantics(
                          child: Icon(Icons.description_outlined),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          if (widget.isCurrent()) {
                            widget.openChild(context, child.id);
                          }
                        },
                      ),
                    const SizedBox(height: 12),
                  ],
                  if (paging != null && (paging.hasPrevious || paging.hasNext))
                    Wrap(
                      spacing: 12,
                      children: [
                        if (paging.hasPrevious)
                          OutlinedButton(
                            onPressed: () => _load(_page - 1),
                            child: const Text('Anterior'),
                          ),
                        if (paging.hasNext)
                          OutlinedButton(
                            onPressed: () => _load(_page + 1),
                            child: const Text('Siguiente'),
                          ),
                      ],
                    ),
                ],
              ],
            ),
    );
  }
}
