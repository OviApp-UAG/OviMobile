import 'package:material_ui/material_ui.dart';

class OviApp extends StatelessWidget {
  const OviApp({super.key, this.welcomeActions});

  final Widget? welcomeActions;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OviApp',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF28613D)),
        useMaterial3: true,
      ),
      home: HomePage(actions: welcomeActions),
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key, this.actions});

  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('OviApp')),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'El trabajo de tu rancho, en un solo lugar.',
                  textAlign: TextAlign.center,
                ),
                if (actions case final welcomeActions?) ...[
                  const SizedBox(height: 24),
                  welcomeActions,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
