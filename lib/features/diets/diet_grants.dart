/// Concesiones del vínculo activo que usa la revisión de perfiles y la
/// asignación de dietas (MOB-033).
///
/// Las funciones se habilitan por la concesión individual que entrega el
/// servidor, nunca por el perfil (ADR-004: «facultad permitida por el
/// perfil, concesión efectiva»). Son nombres técnicos; ninguno se muestra en
/// pantalla.
///
/// Se usan los nombres de DOC-002 §1.6.1 (`nutrition.view/manage/validate`).
/// El catálogo de OviAPI (API-009) usa `nutrition.read` y
/// `nutrition.manage_draft` para las dos primeras: es una duda declarada en
/// `docs/MOB-033.md`, no se traduce aquí.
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
    return DietGrants(
      canView: granted.contains(nutritionViewPermission),
      canValidate: granted.contains(nutritionValidatePermission),
      // DOC-002 §1.6.8 dice «Perfil autorizado para esa asignación» sin
      // nombrar una concesión. Los actores de CU-08 que asignan son el dueño
      // o encargado habilitado (`nutrition.manage`) y el veterinario
      // competente (`nutrition.validate`); además hace falta consultar.
      // Duda declarada en `docs/MOB-033.md`.
      canAssign:
          granted.contains(nutritionViewPermission) &&
          (granted.contains(nutritionManagePermission) ||
              granted.contains(nutritionValidatePermission)),
    );
  }

  final bool canView;
  final bool canValidate;
  final bool canAssign;

  bool get any => canView || canValidate || canAssign;
}
