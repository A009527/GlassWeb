import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models.dart';
import '../../../core/providers.dart';
import '../../onboarding/application/rootfs_controller.dart' show describeError;

class ServicesState {
  const ServicesState({
    this.services = const [],
    this.loaded = false,
    this.busy = const {},
    this.error,
  });

  final List<ServiceInfo> services;
  final bool loaded;

  /// Service ids with an action in flight; '*' means a bulk action is running.
  final Set<String> busy;
  final String? error;

  bool get anyBusy => busy.isNotEmpty;

  ServiceInfo? byId(String id) {
    for (final s in services) {
      if (s.id == id) return s;
    }
    return null;
  }

  ServicesState copyWith({
    List<ServiceInfo>? services,
    bool? loaded,
    Set<String>? busy,
    String? error,
    bool clearError = false,
  }) {
    return ServicesState(
      services: services ?? this.services,
      loaded: loaded ?? this.loaded,
      busy: busy ?? this.busy,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final servicesProvider = NotifierProvider<ServicesController, ServicesState>(
  ServicesController.new,
);

class ServicesController extends Notifier<ServicesState> {
  static const _order = ['nginx', 'apache', 'ftp', 'php', 'mysql'];
  // Precomputed lookup; the previous comparator called List.indexOf() on every
  // comparison while sorting service updates coming from the native stream.
  static final Map<String, int> _orderIndex = {
    for (var i = 0; i < _order.length; i++) _order[i]: i,
  };
  StreamSubscription<ServiceInfo>? _subscription;

  @override
  ServicesState build() {
    _subscription?.cancel();
    _subscription = ref.read(engineProvider).serviceEvents().listen(_upsert);
    ref.onDispose(() => _subscription?.cancel());
    Future.microtask(refresh);
    return const ServicesState();
  }

  List<ServiceInfo> _sorted(Iterable<ServiceInfo> items) {
    final list = items.toList();
    list.sort((a, b) {
      // Unknown ids keep sorting first, matching the old List.indexOf() == -1 behavior.
      final ai = _orderIndex[a.id] ?? -1;
      final bi = _orderIndex[b.id] ?? -1;
      return ai.compareTo(bi);
    });
    return list;
  }

  void _upsert(ServiceInfo info) {
    final map = {for (final s in state.services) s.id: s};
    map[info.id] = info;
    state = state.copyWith(
      services: _sorted(map.values),
      loaded: true,
      clearError: true,
    );
  }

  Future<void> refresh() async {
    try {
      final list = await ref.read(engineProvider).getServices();
      state = state.copyWith(
        services: _sorted(list),
        loaded: true,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(loaded: true, error: describeError(e));
    }
  }

  Future<String?> start(String id) =>
      _run(id, () => ref.read(engineProvider).startService(id));

  Future<String?> stop(String id) =>
      _run(id, () => ref.read(engineProvider).stopService(id));

  Future<String?> restart(String id) =>
      _run(id, () => ref.read(engineProvider).restartService(id));

  Future<String?> _run(String id, Future<ServiceInfo> Function() action) async {
    if (state.busy.contains(id) || state.busy.contains('*')) return null;
    state = state.copyWith(busy: {...state.busy, id}, clearError: true);
    try {
      final info = await action();
      _upsert(info);
      return null;
    } catch (e) {
      final message = describeError(e);
      await refresh();
      state = state.copyWith(error: message);
      return message;
    } finally {
      state = state.copyWith(busy: {...state.busy}..remove(id));
    }
  }

  Future<String?> startAll() async {
    if (state.busy.contains('*')) return null;
    state = state.copyWith(busy: {...state.busy, '*'}, clearError: true);
    try {
      final result = await ref.read(engineProvider).startAll();
      final error = result.errors.isEmpty ? null : result.errors.join('\n');
      state = state.copyWith(
        services: _sorted(result.services),
        loaded: true,
        error: error,
        clearError: error == null,
      );
      return error;
    } catch (e) {
      final message = describeError(e);
      state = state.copyWith(error: message);
      return message;
    } finally {
      state = state.copyWith(busy: {...state.busy}..remove('*'));
    }
  }

  Future<String?> stopAll() async {
    if (state.busy.contains('*')) return null;
    state = state.copyWith(busy: {...state.busy, '*'}, clearError: true);
    try {
      final result = await ref.read(engineProvider).stopAll();
      final error = result.errors.isEmpty ? null : result.errors.join('\n');
      state = state.copyWith(
        services: _sorted(result.services),
        loaded: true,
        error: error,
        clearError: error == null,
      );
      return error;
    } catch (e) {
      final message = describeError(e);
      state = state.copyWith(error: message);
      return message;
    } finally {
      state = state.copyWith(busy: {...state.busy}..remove('*'));
    }
  }
}
