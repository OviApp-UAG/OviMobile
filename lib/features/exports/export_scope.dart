import 'package:material_ui/material_ui.dart';

import 'export_service.dart';
import 'online_export_gateway.dart';

class ExportServiceScope extends InheritedWidget {
  const ExportServiceScope({
    super.key,
    required this.service,
    this.onlineGateway,
    required super.child,
  });
  final ExportService? service;
  final OnlineExportGateway? onlineGateway;
  static ExportService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ExportServiceScope>()?.service;
  static OnlineExportGateway? maybeOnlineOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ExportServiceScope>()
      ?.onlineGateway;
  @override
  bool updateShouldNotify(ExportServiceScope oldWidget) =>
      service != oldWidget.service || onlineGateway != oldWidget.onlineGateway;
}
