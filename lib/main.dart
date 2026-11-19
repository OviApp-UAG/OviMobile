import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'config/api_config.dart';

void main() {
  runApp(OviApp(apiConfig: ApiConfig.fromEnvironment()));
}
