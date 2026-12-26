import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models.dart';
import '../../../core/providers.dart';

final settingsProvider =
    AsyncNotifierProvider<SettingsController, EngineSettings>(
      SettingsController.new,
    );

class SettingsController extends AsyncNotifier<EngineSettings> {
  @override
  Future<EngineSettings> build() => ref.read(engineProvider).getSettings();

  /// Persists a partial update and publishes the new settings.
  Future<void> apply(Map<String, dynamic> values) async {
    final updated = await ref.read(engineProvider).updateSettings(values);
    state = AsyncData(updated);
  }

  Future<void> reload() async {
    state = await AsyncValue.guard(
      () => ref.read(engineProvider).getSettings(),
    );
  }
}

/// True when the user asked for reduced animation (static background, no pulses).
final reducedMotionProvider = Provider<bool>((ref) {
  final settings = ref.watch(settingsProvider);
  return settings.asData?.value.reducedMotion ?? false;
});
