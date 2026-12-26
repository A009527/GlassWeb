import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models.dart';
import '../../../core/providers.dart';
import '../../onboarding/application/rootfs_controller.dart' show describeError;

class SitesState {
  const SitesState({
    this.sites = const [],
    this.loaded = false,
    this.busy = false,
    this.error,
  });

  final List<Site> sites;
  final bool loaded;
  final bool busy;
  final String? error;

  SitesState copyWith({
    List<Site>? sites,
    bool? loaded,
    bool? busy,
    String? error,
    bool clearError = false,
  }) {
    return SitesState(
      sites: sites ?? this.sites,
      loaded: loaded ?? this.loaded,
      busy: busy ?? this.busy,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final sitesProvider = NotifierProvider<SitesController, SitesState>(
  SitesController.new,
);

class SitesController extends Notifier<SitesState> {
  @override
  SitesState build() {
    Future.microtask(refresh);
    return const SitesState();
  }

  Future<void> refresh() async {
    try {
      final list = await ref.read(engineProvider).listSites();
      state = state.copyWith(sites: list, loaded: true, clearError: true);
    } catch (e) {
      state = state.copyWith(loaded: true, error: describeError(e));
    }
  }

  Future<String?> add({
    required String name,
    required String dir,
    required int port,
    required String engine,
  }) async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      await ref
          .read(engineProvider)
          .addSite(name: name, dir: dir, port: port, engine: engine);
      await refresh();
      return null;
    } catch (e) {
      final message = describeError(e);
      state = state.copyWith(error: message);
      return message;
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  Future<String?> remove(String id, {bool deleteFiles = true}) async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      await ref.read(engineProvider).removeSite(id, deleteFiles: deleteFiles);
      await refresh();
      return null;
    } catch (e) {
      final message = describeError(e);
      state = state.copyWith(error: message);
      return message;
    } finally {
      state = state.copyWith(busy: false);
    }
  }
}
