import 'package:material_ui/material_ui.dart';

import '../storage/local_store_controller.dart';
import '../storage/local_store_failure.dart';
import 'status_views.dart';

/// Título del aviso cuando el almacenamiento local no se pudo abrir.
const String localStoreFailureTitle =
    'No se pudo abrir lo guardado en este teléfono';

/// Frase común de todos los mensajes: lo pendiente no se borró.
const String localStoreNothingDeletedText =
    'Lo que tenías pendiente en este teléfono no se borró.';

/// Mensaje para la persona según el fallo, en español llano y sin datos
/// técnicos. Siempre aclara que no se borró nada y qué hacer.
String localStoreFailureMessage(LocalStoreFailure failure) {
  const keep =
      'No desinstales OviApp ni borres sus datos: perderías lo que '
      'aún no se envía.';
  final what = switch (failure) {
    SchemaNewerThanApp() =>
      'Lo guardado viene de una versión más nueva de OviApp. '
          '$localStoreNothingDeletedText Actualiza OviApp a la versión más '
          'reciente para volver a usarlo.',
    MigrationFailed() =>
      'OviApp no pudo preparar lo guardado para esta versión. '
          '$localStoreNothingDeletedText Cierra OviApp y vuelve a abrirla; '
          'si el aviso sigue, contacta a soporte de OviApp.',
    AccountMismatch() =>
      'Lo guardado en este teléfono no corresponde a esta cuenta, por eso '
          'no se abrió. $localStoreNothingDeletedText Contacta a soporte de '
          'OviApp.',
    KeyUnavailable() =>
      'El teléfono no entregó la llave que protege lo guardado. '
          '$localStoreNothingDeletedText Reinicia el teléfono y vuelve a abrir '
          'OviApp; si el aviso sigue, contacta a soporte de OviApp.',
    OpenFailed() =>
      'Ocurrió un problema al leer lo guardado. '
          '$localStoreNothingDeletedText Cierra OviApp y vuelve a abrirla; si '
          'el aviso sigue, contacta a soporte de OviApp.',
    CloseUncertain() =>
      'OviApp no pudo confirmar el cierre de lo guardado. '
          '$localStoreNothingDeletedText Reinicia el teléfono antes de volver '
          'a abrir OviApp. Si el aviso sigue, contacta a soporte de OviApp.',
  };
  return '$what $keep';
}

/// Aviso persistente cuando el almacenamiento de la cuenta no se pudo abrir.
///
/// No ofrece borrar ni reintentar borrando: los datos quedan intactos.
/// Sin fallo no ocupa espacio.
class LocalStoreNotice extends StatelessWidget {
  const LocalStoreNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = LocalStoreScope.maybeOf(context);
    final state = controller?.state;
    if (state is! LocalStoreFailed) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: StatusPanel(
        kind: StatusKind.error,
        title: state.failure is CloseUncertain
            ? 'No se pudo confirmar el cierre del almacenamiento local'
            : localStoreFailureTitle,
        message: localStoreFailureMessage(state.failure),
        liveRegion: true,
      ),
    );
  }
}
