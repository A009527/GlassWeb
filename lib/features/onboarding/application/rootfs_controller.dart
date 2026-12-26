import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/engine_client.dart';
import '../../../core/models.dart';
import '../../../core/providers.dart';
import '../../settings/application/settings_controller.dart';

class RootfsState {
  const RootfsState({
    this.status,
    this.loading = true,
    this.manifest,
    this.manifestUrl = '',
    this.progress,
    this.error,
    this.integrity,
    this.installing = false,
  });

  final RootfsStatus? status;
  final bool loading;
  final RootfsManifest? manifest;
  final String manifestUrl;
  final RootfsProgress? progress;
  final String? error;
  final IntegrityResult? integrity;
  final bool installing;

  bool get installed => status?.installed ?? false;

  RootfsState copyWith({
    RootfsStatus? status,
    bool? loading,
    RootfsManifest? manifest,
    bool clearManifest = false,
    String? manifestUrl,
    RootfsProgress? progress,
    bool clearProgress = false,
    String? error,
    bool clearError = false,
    IntegrityResult? integrity,
    bool? installing,
  }) {
    return RootfsState(
      status: status ?? this.status,
      loading: loading ?? this.loading,
      manifest: clearManifest ? null : (manifest ?? this.manifest),
      manifestUrl: manifestUrl ?? this.manifestUrl,
      progress: clearProgress ? null : (progress ?? this.progress),
      error: clearError ? null : (error ?? this.error),
      integrity: integrity ?? this.integrity,
      installing: installing ?? this.installing,
    );
  }
}

final rootfsProvider = NotifierProvider<RootfsController, RootfsState>(
  RootfsController.new,
);

class RootfsController extends Notifier<RootfsState> {
  StreamSubscription<RootfsProgress>? _subscription;

  @override
  RootfsState build() {
    _subscription?.cancel();
    _subscription = ref.read(engineProvider).rootfsEvents().listen(_onProgress);
    ref.onDispose(() => _subscription?.cancel());
    Future.microtask(refresh);
    return const RootfsState();
  }

  void _onProgress(RootfsProgress progress) {
    if (progress.isTerminal) {
      state = state.copyWith(
        progress: progress,
        installing: false,
        error: progress.phase == 'error'
            ? (progress.error ?? progress.message)
            : null,
        clearError: progress.phase != 'error',
        loading: false,
      );
      refresh();
    } else if (progress.isRunning) {
      state = state.copyWith(
        progress: progress,
        installing: true,
        error: null,
        clearError: true,
      );
    }
  }

  Future<void> refresh() async {
    try {
      final engine = ref.read(engineProvider);
      final status = await engine.rootfsStatus();
      var manifestUrl = state.manifestUrl;
      if (manifestUrl.isEmpty) {
        manifestUrl =
            ref.read(settingsProvider).asData?.value.manifestUrl ??
            status.defaultManifestUrl;
      }
      state = state.copyWith(
        status: status,
        loading: false,
        manifestUrl: manifestUrl,
      );
    } catch (e) {
      state = state.copyWith(loading: false, error: describeError(e));
    }
  }

  Future<bool> prepareBundled() async {
    try {
      final source = await ref.read(engineProvider).rootfsBundledManifest();
      if (source == null) return false;
      state = state.copyWith(
        manifest: source.manifest,
        manifestUrl: source.url,
        error: null,
        clearError: true,
        clearProgress: true,
      );
      await install(url: source.url);
      return true;
    } catch (e) {
      state = state.copyWith(error: describeError(e));
      return false;
    }
  }

  /// Lets the user pick a local folder with manifest.json + components.
  /// Returns true when a usable manifest was found.
  Future<bool> pickLocalMirror() async {
    try {
      final source = await ref.read(engineProvider).rootfsPickLocalMirror();
      if (source == null) return false;
      state = state.copyWith(
        manifest: source.manifest,
        manifestUrl: source.url,
        installing: false,
        error: null,
        clearError: true,
        clearProgress: true,
      );
      return true;
    } catch (e) {
      state = state.copyWith(error: describeError(e));
      return false;
    }
  }

  Future<void> install({String? url}) async {
    state = state.copyWith(
      installing: true,
      error: null,
      clearError: true,
      clearProgress: true,
    );
    try {
      await ref
          .read(engineProvider)
          .rootfsInstall(url: url ?? state.manifestUrl);
    } catch (e) {
      state = state.copyWith(installing: false, error: describeError(e));
    }
  }

  Future<void> cancelInstall() async {
    try {
      await ref.read(engineProvider).rootfsCancel();
    } catch (_) {
      // Cancellation is best-effort; the next event will settle the state.
    }
  }

  Future<String?> repair() async {
    state = state.copyWith(
      installing: true,
      error: null,
      clearError: true,
      clearProgress: true,
    );
    try {
      await ref.read(engineProvider).rootfsRepair();
      return null;
    } catch (e) {
      final message = describeError(e);
      state = state.copyWith(installing: false, error: message);
      return message;
    }
  }

  Future<String?> rollback() async {
    try {
      final status = await ref.read(engineProvider).rootfsRollback();
      state = state.copyWith(
        status: status,
        error: null,
        clearError: true,
        clearProgress: true,
        installing: false,
      );
      return null;
    } catch (e) {
      final message = describeError(e);
      state = state.copyWith(error: message);
      return message;
    }
  }

  Future<IntegrityResult?> checkIntegrity() async {
    try {
      final result = await ref.read(engineProvider).rootfsIntegrity();
      state = state.copyWith(integrity: result);
      return result;
    } catch (e) {
      state = state.copyWith(error: describeError(e));
      return null;
    }
  }
}

String describeError(Object error) {
  if (error is EngineException) return error.message;
  return error.toString().replaceFirst('Exception: ', '');
}
