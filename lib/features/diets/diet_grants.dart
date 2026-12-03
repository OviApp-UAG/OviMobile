/// Concesiones del vínculo activo que usa la revisión de perfiles y la
/// asignación de dietas (MOB-033).
///
/// Las funciones se habilitan por la concesión individual que entrega el
/// servidor, nunca por el perfil (ADR-004: «facultad permitida por el
/// perfil, concesión efectiva»). Son nombres técnicos; ninguno se muestra en
/// pantalla.
///
/// Acepta los códigos del catálogo de OviAPI al recibir el vínculo activo.
library;

import '../../session/session_models.dart';

/// Consultar perfiles, fórmulas y asignaciones, y pedir la evaluación
/// aritmética de una fórmula (DOC-002 §1.6.8: «Consulta nutricional»).
const String nutritionViewPermission = 'nutrition.view';

/// Gestionar ingredientes, precios y borradores (dueño o encargado).
const String nutritionManagePermission = 'nutrition.manage';

/// Validar perfiles y versiones de fórmula como profesional (DOC-002
/// §1.6.8). El servidor exige además acreditación profesional verificada;
/// la aplicación no la deduce del perfil.
const String nutritionValidatePermission = 'nutrition.validate';

/// Qué puede hacer el vínculo activo en nutrición.
final class DietGrants {
  const DietGrants({
    required this.canView,
    required this.canValidate,
    required this.canAssign,
  });

  factory DietGrants.of(RanchMembership membership) {
    final granted = membership.permissions;
    final canRead =
        granted.contains('nutrition.read') ||
        granted.contains(nutritionViewPermission);
    final canManageDraft =
        granted.contains('nutrition.manage_draft') ||
        granted.contains(nutritionManagePermission);
    return DietGrants(
      canView: canRead,
      canValidate: granted.contains(nutritionValidatePermission),
      canAssign:
          canRead &&
          (canManageDraft || granted.contains(nutritionValidatePermission)),
    );
  }

  final bool canView;
  final bool canValidate;
  final bool canAssign;

  bool get any => canView || canValidate || canAssign;
}
