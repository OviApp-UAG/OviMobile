/// Catálogo de productos sanitarios del veterinario (reglas de negocio 6.1).
///
/// - Datos mínimos: nombre, tipo y unidad de dosis. El resto se registra
///   cuando se conoce.
/// - El producto es una definición que el veterinario usa en los ranchos que
///   atiende; no comparte tratamientos ni pacientes entre ranchos.
/// - Editar o desactivar crea otra versión; las aplicaciones anteriores
///   conservan la suya.
/// - No se convierten unidades (mg a mL) sin concentración verificada.
library;

enum ProductType {
  vaccine('VACUNA', 'Vacuna'),
  medicine('MEDICAMENTO', 'Medicamento'),
  dewormer('DESPARASITANTE', 'Desparasitante'),
  other('OTRO', 'Otro');

  const ProductType(this.code, this.label);

  final String code;
  final String label;
}

/// Unidades iniciales de 6.1. Se respetan mayúsculas y minúsculas.
const List<String> doseUnits = ['mL', 'L', 'mg', 'g', 'kg', 'UI', 'dosis'];

final class HealthProduct {
  const HealthProduct({
    required this.id,
    required this.version,
    required this.name,
    required this.type,
    required this.unit,
    this.activeIngredient,
    this.concentration,
    this.route,
    this.manufacturer,
    this.source,
    this.active = true,
  });

  final String id;
  final int version;
  final String name;
  final ProductType type;
  final String unit;
  final String? activeIngredient;
  final String? concentration;
  final String? route;
  final String? manufacturer;
  final String? source;
  final bool active;
}

/// Datos que captura el veterinario para crear o editar.
final class ProductInput {
  const ProductInput({
    required this.name,
    required this.type,
    required this.unit,
    this.activeIngredient = '',
    this.concentration = '',
    this.route = '',
    this.manufacturer = '',
    this.source = '',
  });

  final String name;
  final ProductType? type;
  final String? unit;
  final String activeIngredient;
  final String concentration;
  final String route;
  final String manufacturer;
  final String source;

  /// Cuerpo de `POST/PATCH health-products/`; los opcionales vacíos no se envían.
  Map<String, Object?> toJson() {
    String? opt(String v) => v.trim().isEmpty ? null : v.trim();
    return {
      'nombre': name.trim(),
      'tipo': type?.code,
      'unidad': unit,
      if (opt(activeIngredient) != null)
        'principio_activo': opt(activeIngredient),
      if (opt(concentration) != null) 'concentracion': opt(concentration),
      if (opt(route) != null) 'via': opt(route),
      if (opt(manufacturer) != null) 'fabricante': opt(manufacturer),
      if (opt(source) != null) 'fuente': opt(source),
    };
  }
}

/// Errores por campo; vacío significa que se puede enviar.
Map<String, String> validateProduct(ProductInput input) {
  final errors = <String, String>{};
  final name = input.name.trim();
  if (name.isEmpty) {
    errors['nombre'] = 'Escribe el nombre del producto.';
  } else if (name.length > 120) {
    errors['nombre'] = 'Usa hasta 120 caracteres.';
  }
  if (input.type == null) errors['tipo'] = 'Elige el tipo.';
  if (input.unit == null || !doseUnits.contains(input.unit)) {
    errors['unidad'] = 'Elige la unidad de dosis.';
  }
  return errors;
}

sealed class ProductResult<T> {
  const ProductResult();
}

final class ProductOk<T> extends ProductResult<T> {
  const ProductOk(this.value);

  final T value;
}

/// Sin red: el catálogo se administra en línea.
final class ProductOffline<T> extends ProductResult<T> {
  const ProductOffline();
}

final class ProductForbidden<T> extends ProductResult<T> {
  const ProductForbidden();
}

/// Alguien más cambió el producto; hay que recargar.
final class ProductVersionConflict<T> extends ProductResult<T> {
  const ProductVersionConflict();
}

final class ProductFailed<T> extends ProductResult<T> {
  const ProductFailed(this.fieldErrors);

  /// Errores del servidor por campo (ADR-002), si los hubo.
  final Map<String, String> fieldErrors;
}

/// Operaciones en línea sobre `health-products/`.
abstract interface class HealthProductService {
  Future<ProductResult<List<HealthProduct>>> list();

  Future<ProductResult<HealthProduct>> create(ProductInput input);

  /// Crea la versión siguiente de [current].
  Future<ProductResult<HealthProduct>> update(
    HealthProduct current,
    ProductInput input,
  );

  Future<ProductResult<HealthProduct>> setActive(
    HealthProduct current, {
    required bool active,
  });
}
