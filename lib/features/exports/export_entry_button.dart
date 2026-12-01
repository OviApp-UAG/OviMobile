import 'package:material_ui/material_ui.dart';

import 'exports_page.dart';

class ExportEntryButton extends StatelessWidget {
  const ExportEntryButton({super.key});
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('open-exports'),
    onPressed: () => Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: (_) => const ExportsPage())),
    icon: const Icon(Icons.file_download_outlined),
    label: const Text('Exportación'),
  );
}
