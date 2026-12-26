import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_lifecycle.dart';
import '../../../core/models.dart';
import '../../../core/providers.dart';

class LogsState {
  const LogsState({required this.byService, this.revision = 0});

  final Map<String, List<LogEntry>> byService;

  /// Increments on every flush; listeners use it to follow new lines even when
  /// the per-service buffer is already at its maximum length.
  final int revision;

  List<LogEntry> of(String serviceId) => byService[serviceId] ?? const [];
}

final logsProvider = NotifierProvider<LogsController, LogsState>(
  LogsController.new,
);

class LogsController extends Notifier<LogsState> {
  static const _maxLines = 300;
  static const _serviceIds = ['nginx', 'php', 'mysql'];
  static const _flushInterval = Duration(milliseconds: 120);

  StreamSubscription<LogEntry>? _subscription;
  Timer? _flushTimer;
  final Map<String, List<LogEntry>> _pending = {};

  @override
  LogsState build() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _pending.clear();
    _subscription?.cancel();
    _subscription = ref.read(engineProvider).logEvents().listen(_onEntry);
    // Flush whatever accumulated in the background as soon as we are visible again.
    ref.listen<bool>(appResumedProvider, (_, resumed) {
      if (resumed) _flush();
    });
    ref.onDispose(() {
      _subscription?.cancel();
      _flushTimer?.cancel();
    });
    Future.microtask(_loadInitial);
    return const LogsState(byService: {});
  }

  Future<void> _loadInitial() async {
    final engine = ref.read(engineProvider);
    for (final id in _serviceIds) {
      // Don't overwrite lines that already arrived live while loading.
      if (state.byService.containsKey(id) ||
          (_pending[id]?.isNotEmpty ?? false)) {
        continue;
      }
      try {
        final lines = await engine.getServiceLogs(id, limit: 200);
        if (lines.isEmpty) continue;
        final now = DateTime.now();
        final entries = [
          for (final line in lines)
            LogEntry(service: id, line: line, time: now),
        ];
        state = LogsState(
          byService: {...state.byService, id: entries},
          revision: state.revision + 1,
        );
      } catch (_) {
        // A failing service should not break the log view.
      }
    }
  }

  void _onEntry(LogEntry entry) {
    final list = _pending.putIfAbsent(entry.service, () => []);
    list.add(entry);
    if (list.length > _maxLines) {
      list.removeRange(0, list.length - _maxLines);
    }
    // Coalesce bursts of log lines into one state update per ~120 ms so heavy
    // traffic never rebuilds the UI once per line.
    _flushTimer ??= Timer(_flushInterval, _flush);
  }

  void _flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pending.isEmpty) return;
    // While backgrounded keep buffering; data stays in _pending until resume.
    if (!ref.read(appResumedProvider)) return;
    final map = {...state.byService};
    _pending.forEach((id, entries) {
      final merged = [...(map[id] ?? const <LogEntry>[]), ...entries];
      map[id] = merged.length > _maxLines
          ? merged.sublist(merged.length - _maxLines)
          : merged;
    });
    _pending.clear();
    state = LogsState(byService: map, revision: state.revision + 1);
  }

  Future<void> clear(String serviceId) async {
    _pending.remove(serviceId);
    state = LogsState(
      byService: {...state.byService, serviceId: const <LogEntry>[]},
      revision: state.revision + 1,
    );
    try {
      await ref.read(engineProvider).clearServiceLogs(serviceId);
    } catch (_) {
      // Nothing to do: the in-memory buffer is already cleared.
    }
  }
}
