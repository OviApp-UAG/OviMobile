import 'package:material_ui/material_ui.dart';

enum AppSection { home, animals, account, sync }

/// Lets contextual shortcuts navigate to the same destinations as the bar.
class AppSections extends InheritedWidget {
  const AppSections({
    super.key,
    required this.destinations,
    required super.child,
  });

  final Map<AppSection, VoidCallback> destinations;

  static VoidCallback? open(BuildContext context, AppSection section) => context
      .dependOnInheritedWidgetOfExactType<AppSections>()
      ?.destinations[section];

  @override
  bool updateShouldNotify(AppSections oldWidget) =>
      oldWidget.destinations != destinations;
}
