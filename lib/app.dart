import 'package:material_ui/material_ui.dart';

class OviApp extends StatelessWidget {
  const OviApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OviApp',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF28613D)),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('OviApp')),
      body: const SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'El trabajo de tu rancho, en un solo lugar.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
