import 'package:material_ui/material_ui.dart';

import 'ranch_service.dart';

/// Expone el [RanchService] disponible a los widgets descendientes.
///
/// [service] es `null` cuando la aplicación no puede crear ranchos (por
/// ejemplo, sin servidor configurado); en ese caso la interfaz no ofrece
/// «Crear rancho».
class RanchServiceScope extends InheritedWidget {
  const RanchServiceScope({
    super.key,
    required this.service,
    required super.child,
  });

  final RanchService? service;

  /// Servicio para crear ranchos, o `null` si no hay uno disponible.
  static RanchService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RanchServiceScope>()?.service;

  @override
  bool updateShouldNotify(RanchServiceScope oldWidget) =>
      !identical(service, oldWidget.service);
}
