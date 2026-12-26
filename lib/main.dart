import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Debug builds normally paint a bright red error screen when a widget throws.
  // At launch that can flash for a frame before the first real rebuild; show a
  // dark placeholder instead (the error is still printed to the log).
  ErrorWidget.builder = (details) {
    debugPrint('Widget build error: ${details.exceptionAsString()}');
    return const ColoredBox(color: Color(0xFF0B1026), child: SizedBox.expand());
  };
  runApp(const ProviderScope(child: GlassWebApp()));
}
