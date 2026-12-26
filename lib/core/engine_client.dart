import 'package:flutter/services.dart';

import 'models.dart';

/// Error raised by the native engine; [message] is safe to show in the UI.
class EngineException implements Exception {
  EngineException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// Abstraction over the native Android engine so widgets and tests can run
/// against a fake implementation.
abstract class EngineClient {
  Future<EngineInfo> getInfo();

  Future<EngineSettings> getSettings();
  Future<EngineSettings> updateSettings(Map<String, dynamic> values);

  Future<List<ServiceInfo>> getServices();
  Future<ServiceInfo> startService(String id);
  Future<ServiceInfo> stopService(String id);
  Future<ServiceInfo> restartService(String id);
  Future<StartAllResult> startAll();
  Future<StartAllResult> stopAll();
  Future<List<String>> getServiceLogs(String id, {int limit = 200});
  Future<void> clearServiceLogs(String id);
  Future<SystemStats> getStats();
  Future<bool> portAvailable(int port, {String host = '127.0.0.1'});

  Future<void> openUrl(String url);

  Future<RootfsStatus> rootfsStatus();
  Future<IntegrityResult> rootfsIntegrity();
  Future<RootfsManifest> rootfsFetchManifest(String url);

  /// Data rootfs bundled in APK assets, or null when the APK has none.
  Future<ManifestSource?> rootfsBundledManifest();

  /// Lets the user pick a local folder containing manifest.json + component archives.
  /// Returns null when the picker was cancelled.
  Future<ManifestSource?> rootfsPickLocalMirror();
  Future<void> rootfsInstall({String? url});
  Future<void> rootfsCancel();
  Future<void> rootfsRepair();
  Future<RootfsStatus> rootfsRollback();

  Future<List<FileEntry>> listDir(String path);
  Future<FileContent> readTextFile(String path);
  Future<void> writeTextFile(String path, String content);
  Future<void> createDir(String path);
  Future<void> deletePath(String path);
  Future<void> renamePath(String path, String newName);
  Future<ExportResult> exportZip(String path);

  /// Returns null when the user cancelled the system picker.
  Future<ExportResult?> importArchive();

  Future<TerminalResult> runTerminal(String command);
  Future<void> cancelTerminal();

  Future<List<Site>> listSites();
  Future<Site> addSite({
    required String name,
    required String dir,
    required int port,
    required String engine,
  });
  Future<List<Site>> removeSite(String id, {bool deleteFiles = true});

  Future<List<ProxyRoute>> listProxyRoutes();
  Future<ProxyRoute> addProxyRoute({required int port, required String target});
  Future<List<ProxyRoute>> removeProxyRoute(String id);

  Future<void> changeMysqlPassword(String password);
  Future<String> noipUpdate();

  Stream<ServiceInfo> serviceEvents();
  Stream<LogEntry> logEvents();
  Stream<RootfsProgress> rootfsEvents();
}

class PlatformEngineClient implements EngineClient {
  static const MethodChannel _methods = MethodChannel('glassweb/engine');
  static const EventChannel _serviceEvents = EventChannel(
    'glassweb/service_events',
  );
  static const EventChannel _logEvents = EventChannel('glassweb/log_events');
  static const EventChannel _rootfsEvents = EventChannel(
    'glassweb/rootfs_events',
  );

  Future<T> _invoke<T>(String method, [Map<String, dynamic>? args]) async {
    try {
      final result = await _methods.invokeMethod<dynamic>(method, args);
      return result as T;
    } on PlatformException catch (e) {
      throw EngineException(e.message ?? '引擎错误 (${e.code})', code: e.code);
    } on MissingPluginException {
      throw EngineException(
        '原生引擎不可用（请在 Android 设备上运行）',
        code: 'missing_plugin',
      );
    }
  }

  Map<String, dynamic> _map(dynamic value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    throw EngineException('引擎返回了意外的数据格式');
  }

  @override
  Future<EngineInfo> getInfo() async =>
      EngineInfo.fromMap(_map(await _invoke<dynamic>('getInfo')));

  @override
  Future<EngineSettings> getSettings() async =>
      EngineSettings.fromMap(_map(await _invoke<dynamic>('getSettings')));

  @override
  Future<EngineSettings> updateSettings(Map<String, dynamic> values) async =>
      EngineSettings.fromMap(
        _map(await _invoke<dynamic>('updateSettings', values)),
      );

  @override
  Future<List<ServiceInfo>> getServices() async {
    final list = await _invoke<dynamic>('getServices') as List;
    return list.whereType<Map>().map(ServiceInfo.fromMap).toList();
  }

  @override
  Future<ServiceInfo> startService(String id) async => ServiceInfo.fromMap(
    _map(await _invoke<dynamic>('startService', {'id': id})),
  );

  @override
  Future<ServiceInfo> stopService(String id) async => ServiceInfo.fromMap(
    _map(await _invoke<dynamic>('stopService', {'id': id})),
  );

  @override
  Future<ServiceInfo> restartService(String id) async => ServiceInfo.fromMap(
    _map(await _invoke<dynamic>('restartService', {'id': id})),
  );

  @override
  Future<StartAllResult> startAll() async =>
      StartAllResult.fromMap(_map(await _invoke<dynamic>('startAll')));

  @override
  Future<StartAllResult> stopAll() async =>
      StartAllResult.fromMap(_map(await _invoke<dynamic>('stopAll')));

  @override
  Future<List<String>> getServiceLogs(String id, {int limit = 200}) async {
    final list = await _invoke<dynamic>('getServiceLogs', {
      'id': id,
      'limit': limit,
    }) as List;
    return list.whereType<String>().toList();
  }

  @override
  Future<void> clearServiceLogs(String id) async {
    await _invoke<dynamic>('clearServiceLogs', {'id': id});
  }

  @override
  Future<SystemStats> getStats() async =>
      SystemStats.fromMap(_map(await _invoke<dynamic>('getStats')));

  @override
  Future<bool> portAvailable(int port, {String host = '127.0.0.1'}) async =>
      await _invoke<bool>('portAvailable', {'port': port, 'host': host});

  @override
  Future<void> openUrl(String url) async {
    await _invoke<dynamic>('openUrl', {'url': url});
  }

  @override
  Future<RootfsStatus> rootfsStatus() async =>
      RootfsStatus.fromMap(_map(await _invoke<dynamic>('rootfsStatus')));

  @override
  Future<IntegrityResult> rootfsIntegrity() async =>
      IntegrityResult.fromMap(_map(await _invoke<dynamic>('rootfsIntegrity')));

  @override
  Future<RootfsManifest> rootfsFetchManifest(String url) async {
    final result = _map(
      await _invoke<dynamic>('rootfsFetchManifest', {'url': url}),
    );
    return RootfsManifest.fromMap(_map(result['manifest']));
  }

  @override
  Future<ManifestSource?> rootfsBundledManifest() async {
    final result = _map(await _invoke<dynamic>('rootfsBundledManifest'));
    if (result['available'] != true) return null;
    return ManifestSource(
      manifest: RootfsManifest.fromMap(_map(result['manifest'])),
      url: result['url'] as String? ?? 'asset://bundled',
    );
  }

  @override
  Future<ManifestSource?> rootfsPickLocalMirror() async {
    final result = _map(await _invoke<dynamic>('rootfsPickLocalMirror'));
    if (result['cancelled'] == true) return null;
    return ManifestSource(
      manifest: RootfsManifest.fromMap(_map(result['manifest'])),
      url: result['url'] as String? ?? '',
    );
  }

  @override
  Future<void> rootfsInstall({String? url}) async {
    await _invoke<dynamic>('rootfsInstall', {'url': url});
  }

  @override
  Future<void> rootfsCancel() async {
    await _invoke<dynamic>('rootfsCancel');
  }

  @override
  Future<void> rootfsRepair() async {
    await _invoke<dynamic>('rootfsRepair');
  }

  @override
  Future<RootfsStatus> rootfsRollback() async =>
      RootfsStatus.fromMap(_map(await _invoke<dynamic>('rootfsRollback')));

  @override
  Future<List<FileEntry>> listDir(String path) async {
    final list = await _invoke<dynamic>('listDir', {'path': path}) as List;
    return list.whereType<Map>().map(FileEntry.fromMap).toList();
  }

  @override
  Future<FileContent> readTextFile(String path) async => FileContent.fromMap(
    _map(await _invoke<dynamic>('readTextFile', {'path': path})),
  );

  @override
  Future<void> writeTextFile(String path, String content) async {
    await _invoke<dynamic>('writeTextFile', {'path': path, 'content': content});
  }

  @override
  Future<void> createDir(String path) async {
    await _invoke<dynamic>('createDir', {'path': path});
  }

  @override
  Future<void> deletePath(String path) async {
    await _invoke<dynamic>('deletePath', {'path': path});
  }

  @override
  Future<void> renamePath(String path, String newName) async {
    await _invoke<dynamic>('renamePath', {'path': path, 'newName': newName});
  }

  @override
  Future<ExportResult> exportZip(String path) async => ExportResult.fromMap(
    _map(await _invoke<dynamic>('exportZip', {'path': path})),
  );

  @override
  Future<ExportResult?> importArchive() async {
    final result = _map(await _invoke<dynamic>('importArchive'));
    if (result['cancelled'] == true) return null;
    return ExportResult.fromMap(result);
  }

  @override
  Future<TerminalResult> runTerminal(String command) async =>
      TerminalResult.fromMap(
        _map(await _invoke<dynamic>('runTerminal', {'command': command})),
      );

  @override
  Future<void> cancelTerminal() async {
    await _invoke<dynamic>('cancelTerminal');
  }

  @override
  Future<List<Site>> listSites() async {
    final list = await _invoke<dynamic>('sitesList') as List;
    return list.whereType<Map>().map(Site.fromMap).toList();
  }

  @override
  Future<Site> addSite({
    required String name,
    required String dir,
    required int port,
    required String engine,
  }) async {
    final result = _map(
      await _invoke<dynamic>('siteAdd', {
        'name': name,
        'dir': dir,
        'port': port,
        'engine': engine,
      }),
    );
    return Site.fromMap(result);
  }

  @override
  Future<List<Site>> removeSite(String id, {bool deleteFiles = true}) async {
    final list = await _invoke<dynamic>('siteRemove', {
      'id': id,
      'deleteFiles': deleteFiles,
    }) as List;
    return list.whereType<Map>().map(Site.fromMap).toList();
  }

  @override
  Future<List<ProxyRoute>> listProxyRoutes() async {
    final list = await _invoke<dynamic>('proxyList') as List;
    return list.whereType<Map>().map(ProxyRoute.fromMap).toList();
  }

  @override
  Future<ProxyRoute> addProxyRoute({
    required int port,
    required String target,
  }) async {
    final result = _map(
      await _invoke<dynamic>('proxyAdd', {'port': port, 'target': target}),
    );
    return ProxyRoute.fromMap(result);
  }

  @override
  Future<List<ProxyRoute>> removeProxyRoute(String id) async {
    final list = await _invoke<dynamic>('proxyRemove', {'id': id}) as List;
    return list.whereType<Map>().map(ProxyRoute.fromMap).toList();
  }

  @override
  Future<void> changeMysqlPassword(String password) async {
    await _invoke<dynamic>('changeMysqlPassword', {'password': password});
  }

  @override
  Future<String> noipUpdate() async {
    final result = await _invoke<dynamic>('noipUpdate');
    return result?.toString() ?? '';
  }

  @override
  Stream<ServiceInfo> serviceEvents() => _serviceEvents
      .receiveBroadcastStream()
      .where((event) => event is Map)
      .map((event) => ServiceInfo.fromMap(event as Map));

  @override
  Stream<LogEntry> logEvents() => _logEvents
      .receiveBroadcastStream()
      .where((event) => event is Map)
      .map((event) => LogEntry.fromMap(event as Map));

  @override
  Stream<RootfsProgress> rootfsEvents() => _rootfsEvents
      .receiveBroadcastStream()
      .where((event) => event is Map)
      .map((event) => RootfsProgress.fromMap(event as Map));
}
