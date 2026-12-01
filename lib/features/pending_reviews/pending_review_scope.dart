/// Dependencias de «Pendientes del rancho» (MOB-018) para las pantallas.
library;

import 'package:material_ui/material_ui.dart';

import '../evidence/evidence_source.dart';
import '../evidence/image_processor.dart';
import 'pending_review_operations.dart';
import 'pending_review_service.dart';

/// Expone el servicio, las escrituras pendientes y el origen de las
/// fotografías. Vive fuera del `MaterialApp`: todo cambio de sesión reinicia
/// el navegador (MOB-006) y lo pendiente debe sobrevivirlo.
class PendingReviewScope extends InheritedNotifier<PendingReviewOperations> {
  const PendingReviewScope({
    super.key,
    required this.service,
    required PendingReviewOperations operations,
    this.evidenceSource,
    this.imageProcessor = const FlutterEvidenceImageProcessor(),
    required super.child,
  }) : super(notifier: operations);

  /// `null` cuando la aplicación no tiene servidor configurado.
  final PendingReviewService? service;

  /// De dónde sale una fotografía (cámara o galería). `null` mientras la
  /// aplicación no tenga un selector de imágenes de plataforma (MOB-014):
  /// entonces adjuntar no se ofrece y la pantalla lo explica.
  final EvidenceSource? evidenceSource;

  /// Convierte y comprime la fotografía elegida (MOB-014).
  final EvidenceImageProcessor imageProcessor;

  PendingReviewOperations get operations => notifier!;

  static PendingReviewScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PendingReviewScope>();

  @override
  bool updateShouldNotify(PendingReviewScope oldWidget) =>
      super.updateShouldNotify(oldWidget) ||
      !identical(service, oldWidget.service) ||
      !identical(evidenceSource, oldWidget.evidenceSource) ||
      !identical(imageProcessor, oldWidget.imageProcessor);
}
