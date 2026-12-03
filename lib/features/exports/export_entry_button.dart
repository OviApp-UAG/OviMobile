import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import 'exports_page.dart';
import 'export_service.dart';

class ExportEntryButton extends StatelessWidget {
  const ExportEntryButton({super.key});
  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
    if (session is! ActiveSession ||
        !canExportData(session.effectivePermissions)) {
      return const SizedBox.shrink();
    }
    return OutlinedButton.icon(
      key: const Key('open-exports'),
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => const ExportsPage()),
      ),
      icon: const Icon(Icons.file_download_outlined),
      label: const Text('Exportación'),
    );
  }
}
