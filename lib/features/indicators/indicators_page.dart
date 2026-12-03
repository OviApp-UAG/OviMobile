import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../ui/status_views.dart';
import 'indicator_models.dart';
import 'indicator_service.dart';

class IndicatorsPage extends StatefulWidget {
  const IndicatorsPage({super.key});

  @override
  State<IndicatorsPage> createState() => _IndicatorsPageState();
}

class _IndicatorsPageState extends State<IndicatorsPage> {
  Future<IndicatorListResult>? _request;
  String? _ranchId;

  @override
  Widget build(BuildContext context) {
    final state = SessionScope.of(context).state;
    if (state is! ActiveSession || state.activeMembership == null) {
      return const _Notice(
        kind: StatusKind.info,
        title: 'Selecciona un rancho para consultar indicadores.',
        message: 'Los resultados siempre corresponden al rancho activo.',
      );
    }
    final membership = state.activeMembership!;
    if (!membership.isActive) {
      return const _Notice(
        kind: StatusKind.warning,
        title: 'El vínculo del rancho no está activo.',
        message: 'No se pueden consultar datos de un vínculo inactivo.',
      );
    }
    final ranchId = membership.ranch.id;
    final service = IndicatorServiceScope.maybeOf(context);
    if (service == null) {
      return const _Notice(
        kind: StatusKind.warning,
        title: 'Indicadores no disponibles.',
        message: 'Esta versión no tiene configurada la consulta al servidor.',
      );
    }
    if (_ranchId != ranchId || _request == null) {
      _ranchId = ranchId;
      _request = service.loadIndicators(ranchId: ranchId);
    }
    final canViewFinance = membership.permissions.contains('finance.view');
    return FutureBuilder<IndicatorListResult>(
      future: _request,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final result = snapshot.data;
        if (result is IndicatorListFailed) {
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              StatusPanel(
                kind: StatusKind.error,
                title: result.message.title,
                message: result.message.action,
                supportReference: result.supportReference,
                actionLabel: 'Reintentar',
                actionIcon: Icons.refresh,
                onAction: () => setState(() {
                  _request = service.loadIndicators(ranchId: ranchId);
                }),
              ),
            ],
          );
        }
        if (result is! IndicatorListLoaded) {
          return const _Notice(
            kind: StatusKind.error,
            title: 'No fue posible consultar los indicadores.',
            message: 'Intenta de nuevo más tarde.',
          );
        }
        final visible = result.indicators
            .where((item) => canViewFinance || !item.isEconomic)
            .toList(growable: false);
        return ListView(
          key: ValueKey(ranchId),
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          children: [
            const SectionHeading('Indicadores', large: true),
            const SizedBox(height: 4),
            Text(state.activeRanch!.name),
            const SizedBox(height: 16),
            if (visible.isEmpty)
              const StatusPanel(
                kind: StatusKind.empty,
                title: 'No hay indicadores para mostrar.',
                message:
                    'Cuando existan resultados del rancho, aparecerán aquí.',
              )
            else
              for (final indicator in visible) ...[
                _IndicatorResult(indicator: indicator),
                const Divider(height: 1),
              ],
          ],
        );
      },
    );
  }
}

class _IndicatorResult extends StatelessWidget {
  const _IndicatorResult({required this.indicator});
  final RanchIndicator indicator;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final indicator = this.indicator;
    final value = indicator.hasNoBase
        ? 'Sin base evaluable · Denominador 0'
        : _formatValue(indicator.value!, indicator.unit);
    final reproductiveNote =
        indicator.code.toLowerCase().contains('preg') ||
            indicator.name.toLowerCase().contains('preñez')
        ? 'Los casos sin diagnóstico se muestran como “Sin diagnóstico '
              'registrado” o “Pendiente de evaluación”; no implican un '
              'diagnóstico reproductivo.'
        : null;
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(indicator.name, style: theme.textTheme.titleMedium),
            Text(value, style: theme.textTheme.headlineSmall),
            Text(
              '${indicator.period ?? 'Periodo no especificado'} · Corte ${_date(indicator.cutoffDate)}',
              style: theme.textTheme.bodyMedium,
            ),
            if (indicator.explanation case final explanation?)
              Text(explanation),
            if (indicator.isProvisional)
              Text(
                'Resultado provisional · ${indicator.missingCount} datos faltantes',
                style: TextStyle(color: theme.colorScheme.tertiary),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              childrenPadding: const EdgeInsets.only(bottom: 12),
              title: const Text('Cómo se obtuvo'),
              children: [
                Text('Grupo: ${_groupLabel(indicator.cohort)}'),
                Text('Fórmula: ${indicator.formula}'),
                Text('Numerador: ${_formatNumber(indicator.numerator)}'),
                Text('Denominador: ${_formatNumber(indicator.denominator)}'),
                Text('Versión del resultado: ${indicator.version}'),
                if (indicator.definitionVersion case final version?)
                  Text('Versión de la fórmula: $version'),
                Text('Calidad de los datos: ${_qualityLabel(indicator.quality)}'),
                Text('Datos faltantes: ${indicator.missingCount}'),
                for (final detail in indicator.missingDetails) Text('• $detail'),
                if (indicator.missingCount > indicator.missingDetails.length)
                  const Text('Hay más datos faltantes.'),
                if (reproductiveNote != null) Text(reproductiveNote),
              ],
            ),
          ],
        ),
    );
  }
}

String _qualityLabel(String value) => switch (value.trim().toUpperCase()) {
  'FINAL' => 'Resultado final',
  'PROVISIONAL' => 'Resultado provisional',
  'NOT_CALCULABLE' => 'Sin datos suficientes para calcular',
  _ => 'Sin detalle de calidad',
};

String _groupLabel(String? value) {
  if (value == null) return 'No aplica';
  final identifier = RegExp(
    r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );
  return identifier.hasMatch(value.trim()) ? 'Grupo de este informe' : value;
}

String _formatValue(num value, String unit) {
  final percent =
      unit.toLowerCase() == '%' || unit.toLowerCase().contains('porcentaje');
  return '${value.toStringAsFixed(2)}${percent ? '%' : ' $unit'}';
}

String _formatNumber(num? value) => value?.toString() ?? 'Sin dato';

String _date(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

class _Notice extends StatelessWidget {
  const _Notice({
    required this.kind,
    required this.title,
    required this.message,
  });
  final StatusKind kind;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [StatusPanel(kind: kind, title: title, message: message)],
  );
}
