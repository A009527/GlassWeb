import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_lifecycle.dart';
import '../../../core/models.dart';
import '../../../core/providers.dart';

/// Polls CPU / memory usage every two seconds while the app is in the foreground.
/// Polling pauses in the background so returning from recents doesn't trigger a
/// burst of rebuilds.
final statsProvider = StreamProvider<SystemStats>((ref) async* {
  final engine = ref.watch(engineProvider);
  while (true) {
    if (!ref.read(appResumedProvider)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      continue;
    }
    try {
      yield await engine.getStats();
    } catch (_) {
      // Transient engine errors are ignored; the next tick retries.
    }
    await Future<void>.delayed(const Duration(seconds: 2));
  }
});
