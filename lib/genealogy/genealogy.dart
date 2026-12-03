/// Genealogía de tres generaciones (RF-20, reglas de negocio 5.2).
///
/// - Muestra padres, abuelos y bisabuelos con su certeza.
/// - Externo conocido (con emisor/folio) es distinto de Desconocido.
/// - Dos desconocidos nunca se tratan como el mismo ancestro.
/// - Un ancestro de otro rancho solo muestra lo permitido; no se abre su ficha.
/// - No se certifica parentesco, pureza ni consanguinidad.
library;

enum ParentCertainty {
  confirmed('CONFIRMED', 'Confirmado'),
  declared('DECLARED', 'Declarado'),
  documented('DOCUMENTED', 'Documentado'),
  geneticallyVerified('GENETICALLY_VERIFIED', 'Verificado genéticamente'),
  presumed('PRESUMED', 'Presunto'),
  external('EXTERNAL', 'Externo conocido'),
  unknown('UNKNOWN', 'Desconocido');

  const ParentCertainty(this.code, this.label);

  final String code;
  final String label;

  static ParentCertainty fromCode(String? code) => values.firstWhere(
    (c) => c.code == code,
    // Un código nuevo o ausente no se muestra como confirmado.
    orElse: () => ParentCertainty.unknown,
  );
}

/// Ancestro en una posición del árbol.
///
/// [path] es la ruta desde el animal: `M` madre, `P` padre, `MP` padre de la
/// madre, etc.
final class AncestorNode {
  const AncestorNode({
    required this.path,
    required this.certainty,
    this.animalId,
    this.folio,
    this.name,
    this.accessible = false,
    this.externalIssuer,
    this.externalFolio,
    this.cycle = false,
  });

  final String path;
  final ParentCertainty certainty;
  final String? animalId;
  final String? folio;
  final String? name;

  /// Se puede abrir su ficha en el ámbito actual.
  final bool accessible;
  final String? externalIssuer;
  final String? externalFolio;

  /// La respuesta repetía un animal en su propia línea; se corta aquí.
  final bool cycle;

  int get generation => path.length;
  bool get isKnown => certainty != ParentCertainty.unknown && !cycle;
}

/// Árbol listo para mostrar: siempre 2 + 4 + 8 posiciones.
final class Pedigree {
  const Pedigree(this.rootId, this.nodes);

  final String rootId;
  final List<AncestorNode> nodes;

  List<AncestorNode> generation(int n) => [
    for (final node in nodes)
      if (node.generation == n) node,
  ];

  bool get hasCycle => nodes.any((n) => n.cycle);
}

/// Arma el árbol a partir de `GET A/genealogy/`.
///
/// El servidor devuelve la raíz canónica, nodos con el folio que se puede
/// consultar y vínculos con rol, tipo y certeza independientes.
Pedigree buildPedigree(String rootId, Map<String, Object?> json) {
  final root = _text(json['animal_id']) ?? rootId;
  final nodes = <String, Map<String, Object?>>{
    for (final raw in _list(json['nodos']))
      if (raw is Map<String, Object?> && raw['id'] is String)
        raw['id']! as String: raw,
  };
  final links = <String, Map<String, Object?>>{};
  for (final raw in _list(json['vinculos'])) {
    if (raw is! Map<String, Object?>) continue;
    final child = raw['hijo_id'];
    final role = switch (raw['rol']) {
      'MOTHER' || 'MADRE' => 'M',
      'FATHER' || 'PADRE' => 'P',
      _ => null,
    };
    if (child is String && role != null) {
      links['$child:$role'] = raw;
    }
  }

  final result = <AncestorNode>[];

  void visit(String? childId, String path, Set<String> lineage) {
    for (final letter in ['M', 'P']) {
      final here = '$path$letter';
      final link = childId == null ? null : links['$childId:$letter'];
      final parentId = _text(link?['progenitor_id']);
      final certainty = switch (link?['tipo']) {
        'EXTERNAL' => ParentCertainty.external,
        'UNKNOWN' => ParentCertainty.unknown,
        'PRESUMED' => ParentCertainty.presumed,
        _ =>
          parentId == null && link?['certeza'] != 'EXTERNAL'
              ? ParentCertainty.unknown
              : ParentCertainty.fromCode(_text(link?['certeza'])),
      };

      final isCycle = parentId != null && lineage.contains(parentId);
      final data = parentId == null ? null : nodes[parentId];
      final external = link?['referencia_externa'] ?? data?['externo'];
      final reference = external is Map<String, Object?> ? external : null;
      result.add(
        AncestorNode(
          path: here,
          certainty: isCycle ? ParentCertainty.unknown : certainty,
          animalId: isCycle ? null : parentId,
          folio: isCycle ? null : _text(data?['folio']),
          name: isCycle
              ? null
              : _text(data?['nombre'] ?? reference?['nombre_o_identificador']),
          accessible: !isCycle && data?['accesible'] == true,
          externalIssuer: _text(reference?['emisor']),
          externalFolio: _text(reference?['folio']),
          cycle: isCycle,
        ),
      );
      if (here.length < 3) {
        visit(isCycle ? null : parentId, here, {...lineage, ?parentId});
      }
    }
  }

  visit(root, '', {root});
  result.sort((a, b) {
    final byGen = a.generation.compareTo(b.generation);
    return byGen != 0 ? byGen : a.path.compareTo(b.path);
  });
  return Pedigree(root, result);
}

List<Object?> _list(Object? value) => value is List ? value : const [];
String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

/// Nombre del parentesco para [path]: «Madre», «Abuelo paterno», etc.
String relationLabel(String path) {
  switch (path.length) {
    case 1:
      return path == 'M' ? 'Madre' : 'Padre';
    case 2:
      final side = path[0] == 'M' ? 'materna' : 'paterna';
      final sideM = path[0] == 'M' ? 'materno' : 'paterno';
      return path[1] == 'M' ? 'Abuela $side' : 'Abuelo $sideM';
    case 3:
      final who = path[2] == 'M' ? 'Bisabuela' : 'Bisabuelo';
      final of = path[2] == 'M' ? 'madre' : 'padre';
      return '$who · $of de la ${relationLabel(path.substring(0, 2)).toLowerCase()}'
          .replaceFirst('de la abuelo', 'del abuelo');
    default:
      return 'Ancestro';
  }
}

/// Resultado de consultar la genealogía.
sealed class GenealogyResult {
  const GenealogyResult();
}

final class GenealogyLoaded extends GenealogyResult {
  const GenealogyLoaded(this.pedigree);

  final Pedigree pedigree;
}

final class GenealogyOffline extends GenealogyResult {
  const GenealogyOffline();
}

final class GenealogyNotAllowed extends GenealogyResult {
  const GenealogyNotAllowed();
}

final class GenealogyFailed extends GenealogyResult {
  const GenealogyFailed({this.requestId});

  final String? requestId;
}
