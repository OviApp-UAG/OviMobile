import 'package:material_ui/material_ui.dart';

import '../ui/status_views.dart';

/// Retiro sanitario por destino y avisos de movimiento (MOB-027; reglas 6.1).
///
/// - Muestra el fin más restrictivo de carne y de leche y la última aplicación.
/// - Un periodo desconocido es «Retiro no verificado», nunca cero.
/// - Nunca dice «apto para consumo».
/// - Reconocer un aviso al vender o sacrificar no es autorización sanitaria.

enum WithdrawalDestination {
  meat('CARNE', 'Carne'),
  milk('LECHE', 'Leche');

  const WithdrawalDestination(this.code, this.label);

  final String code;
  final String label;
}

enum WithdrawalStatus {
  active('ACTIVE'),
  notVerified('NOT_VERIFIED'),
  ended('ENDED'),
  noRecord('NO_RECORD');

  const WithdrawalStatus(this.code);

  final String code;

  static WithdrawalStatus fromCode(String? code) => values.firstWhere(
    (s) => s.code == code,
    // Un estado desconocido no se muestra como concluido.
    orElse: () => WithdrawalStatus.notVerified,
  );
}

final class DestinationWithdrawal {
  const DestinationWithdrawal({
    required this.destination,
    required this.status,
    this.endDate,
    this.lastApplication,
  });

  final WithdrawalDestination destination;
  final WithdrawalStatus status;
  final DateTime? endDate;
  final DateTime? lastApplication;

  static DestinationWithdrawal fromJson(
    WithdrawalDestination destination,
    Map<String, Object?>? json,
  ) => DestinationWithdrawal(
    destination: destination,
    status: WithdrawalStatus.fromCode(json?['estado'] as String?),
    endDate: _date(json?['fin']),
    lastApplication: _date(json?['ultima_aplicacion']),
  );

  static DateTime? _date(Object? v) =>
      v is String ? DateTime.tryParse(v) : null;
}

/// Lee `{"CARNE": {...}, "LECHE": {...}}` del servidor.
List<DestinationWithdrawal> parseWithdrawal(Map<String, Object?> json) => [
  for (final d in WithdrawalDestination.values)
    DestinationWithdrawal.fromJson(d, json[d.code] as Map<String, Object?>?),
];

String _fmt(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String withdrawalText(DestinationWithdrawal w) => switch (w.status) {
  WithdrawalStatus.active =>
    'Retiro vigente hasta ${w.endDate == null ? 'fecha sin dato' : _fmt(w.endDate!)}',
  WithdrawalStatus.notVerified =>
    'Retiro no verificado: falta el periodo registrado por el veterinario',
  WithdrawalStatus.ended =>
    'Retiro concluido${w.endDate == null ? '' : ' el ${_fmt(w.endDate!)}'}',
  WithdrawalStatus.noRecord => 'Sin retiro registrado',
};

/// Tarjeta de retiro del animal. No muestra aptitud para consumo.
class WithdrawalCard extends StatelessWidget {
  const WithdrawalCard({super.key, required this.items});

  final List<DestinationWithdrawal> items;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeading('Retiro sanitario'),
            const SizedBox(height: 8),
            for (final w in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      switch (w.status) {
                        WithdrawalStatus.active => Icons.warning_amber,
                        WithdrawalStatus.notVerified => Icons.help_outline,
                        WithdrawalStatus.ended => Icons.check_circle_outline,
                        WithdrawalStatus.noRecord =>
                          Icons.remove_circle_outline,
                      },
                      color: switch (w.status) {
                        WithdrawalStatus.active => colors.error,
                        WithdrawalStatus.notVerified => colors.tertiary,
                        _ => colors.outline,
                      },
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${w.destination.label}: ${withdrawalText(w)}'
                        '${w.lastApplication == null ? '' : '\nÚltima aplicación: ${_fmt(w.lastApplication!)}'}',
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            const Text(
              'Esta información no indica que el animal sea apto para consumo. '
              'Eso lo verifica el responsable competente.',
            ),
          ],
        ),
      ),
    );
  }
}

/// Aviso que el servidor pide reconocer antes de registrar un movimiento.
final class MovementAlert {
  const MovementAlert({
    required this.id,
    required this.version,
    required this.message,
  });

  final String id;
  final int version;
  final String message;

  static MovementAlert fromJson(Map<String, Object?> json) => MovementAlert(
    id: json['alerta_id']! as String,
    version: json['version']! as int,
    message: json['mensaje'] as String? ?? 'Aviso de retiro sanitario',
  );
}

/// Lo que se envía con el movimiento: `alertas_reconocidas` y motivo.
final class AlertAcknowledgement {
  const AlertAcknowledgement(this.alerts, this.reason);

  final List<MovementAlert> alerts;
  final String reason;

  Map<String, Object?> toJson() => {
    'alertas_reconocidas': [
      for (final a in alerts) {'alerta_id': a.id, 'version': a.version},
    ],
    'motivo': reason.trim(),
  };
}

/// Hoja para reconocer los avisos antes de vender, sacrificar o donar.
///
/// Devuelve [AlertAcknowledgement] o `null` si la persona cancela. No bloquea
/// el hecho real: solo deja constancia.
Future<AlertAcknowledgement?> showMovementAlerts(
  BuildContext context,
  List<MovementAlert> alerts,
) => showModalBottomSheet<AlertAcknowledgement>(
  context: context,
  isScrollControlled: true,
  builder: (_) => MovementAlertsSheet(alerts: alerts),
);

class MovementAlertsSheet extends StatefulWidget {
  const MovementAlertsSheet({super.key, required this.alerts});

  final List<MovementAlert> alerts;

  @override
  State<MovementAlertsSheet> createState() => _MovementAlertsSheetState();
}

class _MovementAlertsSheetState extends State<MovementAlertsSheet> {
  final Set<String> _checked = {};
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  bool get _ready =>
      _checked.length == widget.alerts.length && _reason.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeading('Avisos de retiro'),
          const SizedBox(height: 8),
          for (final a in widget.alerts)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _checked.contains(a.id),
              title: Text(a.message),
              subtitle: const Text('Entiendo el aviso'),
              onChanged: (v) => setState(
                () => v == true ? _checked.add(a.id) : _checked.remove(a.id),
              ),
            ),
          TextField(
            controller: _reason,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Motivo del movimiento',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Reconocer el aviso no es una autorización sanitaria ni certifica '
            'que el animal sea apto para consumo.',
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _ready
                ? () => Navigator.of(context)
                      .pop(AlertAcknowledgement(widget.alerts, _reason.text))
                : null,
            child: const Text('Reconocer y continuar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
  }
}
