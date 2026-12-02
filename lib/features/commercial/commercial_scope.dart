import 'package:material_ui/material_ui.dart';

import 'commercial_service.dart';

class CommercialServiceScope extends InheritedWidget {
  const CommercialServiceScope({
    super.key,
    required this.service,
    required super.child,
  });
  final CommercialService? service;

  static CommercialService? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<CommercialServiceScope>()
      ?.service;

  @override
  bool updateShouldNotify(CommercialServiceScope oldWidget) =>
      service != oldWidget.service;
}
