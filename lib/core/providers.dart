import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'engine_client.dart';
import 'models.dart';

/// The native engine bridge. Overridden with a fake in widget tests.
final engineProvider = Provider<EngineClient>((ref) => PlatformEngineClient());

final engineInfoProvider = FutureProvider<EngineInfo>((ref) {
  return ref.watch(engineProvider).getInfo();
});
