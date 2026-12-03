import 'package:material_ui/material_ui.dart';

import '../ui/status_views.dart';
import 'genealogy.dart';

/// Genealogía de un animal: padres, abuelos y bisabuelos (MOB-012).
class GenealogyPage extends StatefulWidget {
  const GenealogyPage({
    super.key,
    required this.folio,
    required this.load,
    this.onOpenAnimal,
  });

  final String folio;
  final Future<GenealogyResult> Function() load;

  /// Abre la ficha de un ancestro accesible en el ámbito actual.
  final void Function(String animalId)? onOpenAnimal;

  @override
  State<GenealogyPage> createState() => _GenealogyPageState();
}

class _GenealogyPageState extends State<GenealogyPage> {
  GenealogyResult? _result;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => _result = null);
    final result = await widget.load();
    if (mounted) setState(() => _result = result);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Genealogía · ${widget.folio}')),
      body: switch (_result) {
        null => const LoadingView(label: 'Cargando genealogía…'),
        GenealogyLoaded(:final pedigree) => _PedigreeView(
          pedigree: pedigree,
          onOpen: widget.onOpenAnimal,
        ),
        GenealogyOffline() => _Failure(
          title: 'Sin conexión.',
          message:
              'La genealogía se consulta en línea. Intenta de nuevo cuando '
              'tengas señal.',
          onRetry: _reload,
        ),
        GenealogyNotAllowed() => const _Failure(
          title: 'No tienes acceso a esta ficha.',
          message: 'Pide al dueño del rancho que revise tus permisos.',
        ),
        GenealogyFailed(:final requestId) => _Failure(
          title: 'No se pudo cargar la genealogía.',
          message: 'Intenta de nuevo en un momento.',
          requestId: requestId,
          onRetry: _reload,
        ),
      },
    );
  }
}

class _Failure extends StatelessWidget {
  const _Failure({
    required this.title,
    required this.message,
    this.requestId,
    this.onRetry,
  });

  final String title;
  final String message;
  final String? requestId;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      StatusPanel(
        kind: StatusKind.error,
        title: title,
        message: message,
        supportReference: requestId,
        actionLabel: onRetry == null ? null : 'Reintentar',
        actionIcon: onRetry == null ? null : Icons.refresh,
        onAction: onRetry,
      ),
    ],
  );
}

class _PedigreeView extends StatelessWidget {
  const _PedigreeView({required this.pedigree, this.onOpen});

  final Pedigree pedigree;
  final void Function(String animalId)? onOpen;

  @override
  Widget build(BuildContext context) {
    final noParents = pedigree.generation(1).every((n) => !n.isKnown);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Es el registro del rancho. No certifica parentesco, pureza ni '
          'ausencia de consanguinidad.',
        ),
        if (pedigree.hasCycle) ...[
          const SizedBox(height: 12),
          const StatusPanel(
            kind: StatusKind.warning,
            title: 'Hay un vínculo que se repite en su propia línea.',
            message:
                'Se muestra como Desconocido. Un animal no puede ser su propio '
                'ancestro; pide una corrección documentada.',
          ),
        ],
        if (noParents) ...[
          const SizedBox(height: 12),
          const StatusPanel(
            kind: StatusKind.info,
            title: 'Padres desconocidos.',
            message:
                'Es válido, por ejemplo, en animales comprados sin registro de '
                'sus padres.',
          ),
        ],
        for (final (gen, title) in [
          (1, 'Padres'),
          (2, 'Abuelos'),
          (3, 'Bisabuelos'),
        ]) ...[
          const SizedBox(height: 16),
          SectionHeading(title),
          const SizedBox(height: 4),
          for (final node in pedigree.generation(gen))
            _AncestorTile(node: node, onOpen: onOpen),
        ],
      ],
    );
  }
}

class _AncestorTile extends StatelessWidget {
  const _AncestorTile({required this.node, this.onOpen});

  final AncestorNode node;
  final void Function(String animalId)? onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (IconData icon, Color color) = switch (node.certainty) {
      ParentCertainty.confirmed => (Icons.verified_outlined, colors.primary),
      ParentCertainty.declared => (Icons.info_outline, colors.primary),
      ParentCertainty.documented || ParentCertainty.geneticallyVerified => (
        Icons.verified_outlined,
        colors.primary,
      ),
      ParentCertainty.presumed => (Icons.help_outline, colors.tertiary),
      ParentCertainty.external => (Icons.open_in_new, colors.secondary),
      ParentCertainty.unknown => (Icons.remove_circle_outline, colors.outline),
    };

    final String title;
    if (!node.isKnown) {
      title = 'Desconocido';
    } else if (node.folio != null) {
      title = node.name == null ? node.folio! : '${node.folio} · ${node.name}';
    } else if (node.externalFolio != null) {
      title = 'Folio externo ${node.externalFolio}';
    } else if (node.name != null) {
      title = node.name!;
    } else {
      title = 'Registrado sin folio visible';
    }

    final details = [
      node.cycle ? 'Vínculo rechazado' : node.certainty.label,
      if (node.externalIssuer != null) 'Emisor: ${node.externalIssuer}',
      if (node.isKnown && !node.accessible && node.animalId != null)
        'De otro rancho: solo se muestran datos permitidos',
    ];

    final canOpen = node.accessible && node.animalId != null && onOpen != null;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text('${relationLabel(node.path)}: $title'),
      subtitle: Text(details.join(' · ')),
      trailing: canOpen ? const Icon(Icons.chevron_right) : null,
      onTap: canOpen ? () => onOpen!(node.animalId!) : null,
    );
  }
}
