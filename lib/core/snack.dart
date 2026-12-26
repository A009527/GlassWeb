import 'package:material_ui/material_ui.dart';

/// Shows a floating glass snack bar, replacing any snack bar already visible.
void showGlassSnack(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      duration: const Duration(seconds: 3),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 96),
    ),
  );
}
