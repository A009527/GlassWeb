import 'dart:async';

import 'package:glassweb/core/engine_client.dart';
import 'package:glassweb/core/models.dart';

/// In-memory engine used by widget tests.
class FakeEngineClient implements EngineClient {
  FakeEngineClient({
    this.installed = true,
    this.bundledAvailable = true,
    bool reducedMotion = true,
  }) : settings = EngineSettings(
         nginxPort: 8080,
         phpPort: 9000,
         mysqlPort: 3306,
         lanEnabled: false,
         keepAwake: true,
         reducedMotion: reducedMotion,
         themeMode: 'dark',
         manifestUrl: 'https://example.com/glassweb/rootfs/manifest.json',
         mysqlRootPassword: 'testpassword123456',
       );

  bool installed;
  bool bundledAvailable;
  String? installError;
  String lastInstallUrl = '';
  EngineSettings settings;
  RootfsManifest? manifest;
  final List<String> rootfsEventsLog = [];

  final _serviceEvents = StreamController<ServiceInfo>.broadcast();
  final _logEvents = StreamController<LogEntry>.broadcast();
  final _rootfsEvents = StreamController<RootfsProgress>.broadcast();
  final Map<String, String> files = {};
  final Map<String, String> logs = {};
  List<Site> sites = [];
  List<ProxyRoute> proxyRoutes = [];
  String? lastMysqlPassword;
  String noipReply = 'good 203.0.113.7';

  List<ServiceInfo> services = [
    const ServiceInfo(
      id: 'nginx',
      name: 'Nginx',
      status: ServiceStatus.stopped,
      port: 8080,
    ),
    const ServiceInfo(
      id: 'php',
      name: 'PHP-FPM',
      status: ServiceStatus.stopped,
      port: 9000,
    ),
    const ServiceInfo(
      id: 'mysql',
      name: 'MariaDB',
      status: ServiceStatus.stopped,
      port: 3306,
    ),
  ];

  void dispose() {
    _serviceEvents.close();
    _logEvents.close();
    _rootfsEvents.close();
  }

  @override
  Future<EngineInfo> getInfo() async => const EngineInfo(
    rootfsDir: '/data/user/0/com.glassweb.app/files/rootfs',
    sitesDir: '/data/user/0/com.glassweb.app/files/data/sites',
    logsDir: '/data/user/0/com.glassweb.app/files/data/logs',
    dataDir: '/data/user/0/com.glassweb.app/files/data',
    abi: 'arm64-v8a',
    abis: ['arm64-v8a', 'armeabi-v7a'],
    appVersion: '1.0.0',
    defaultManifestUrl: 'https://example.com/glassweb/rootfs/manifest.json',
  );

  @override
  Future<EngineSettings> getSettings() async => settings;

  @override
  Future<EngineSettings> updateSettings(Map<String, dynamic> values) async {
    settings = EngineSettings(
      nginxPort: values['nginxPort'] as int? ?? settings.nginxPort,
      phpPort: values['phpPort'] as int? ?? settings.phpPort,
      mysqlPort: values['mysqlPort'] as int? ?? settings.mysqlPort,
      lanEnabled: values['lanEnabled'] as bool? ?? settings.lanEnabled,
      keepAwake: values['keepAwake'] as bool? ?? settings.keepAwake,
      reducedMotion: values['reducedMotion'] as bool? ?? settings.reducedMotion,
      themeMode: values['themeMode'] as String? ?? settings.themeMode,
      manifestUrl: values['manifestUrl'] as String? ?? settings.manifestUrl,
      mysqlRootPassword: settings.mysqlRootPassword,
    );
    return settings;
  }

  @override
  Future<List<ServiceInfo>> getServices() async => services;

  ServiceInfo _setState(String id, ServiceStatus status) {
    final updated = services.map((s) {
      return s.id == id
          ? s.copyWith(
              status: status,
              pid: status == ServiceStatus.running ? 1234 : null,
              clearPid: status != ServiceStatus.running,
            )
          : s;
    }).toList();
    services = updated;
    final info = services.firstWhere((s) => s.id == id);
    _serviceEvents.add(info);
    return info;
  }

  @override
  Future<ServiceInfo> startService(String id) async =>
      _setState(id, ServiceStatus.running);

  @override
  Future<ServiceInfo> stopService(String id) async =>
      _setState(id, ServiceStatus.stopped);

  @override
  Future<ServiceInfo> restartService(String id) async =>
      _setState(id, ServiceStatus.running);

  @override
  Future<StartAllResult> startAll() async {
    for (final s in services) {
      _setState(s.id, ServiceStatus.running);
    }
    return StartAllResult(services: services, errors: const []);
  }

  @override
  Future<StartAllResult> stopAll() async {
    for (final s in services) {
      _setState(s.id, ServiceStatus.stopped);
    }
    return StartAllResult(services: services, errors: const []);
  }

  @override
  Future<List<String>> getServiceLogs(String id, {int limit = 200}) async {
    final raw = logs[id] ?? '';
    if (raw.isEmpty) return const [];
    return raw.split('\n').take(limit).toList();
  }

  @override
  Future<void> clearServiceLogs(String id) async {
    logs[id] = '';
  }

  @override
  Future<SystemStats> getStats() async =>
      const SystemStats(cpuPercent: 1.5, memoryMb: 64, runningCount: 0);

  @override
  Future<bool> portAvailable(int port, {String host = '127.0.0.1'}) async =>
      true;

  @override
  Future<void> openUrl(String url) async {}

  @override
  Future<RootfsStatus> rootfsStatus() async => RootfsStatus(
    installed: installed,
    installedVersion: installed ? '1.0.0' : null,
    installedAt: installed ? DateTime(2026, 12, 25) : null,
    arch: installed ? 'arm64-v8a' : null,
    sourceUrl: settings.manifestUrl,
    criticalFiles: const ['bin/nginx', 'bin/php-fpm', 'bin/mariadbd'],
    canRollback: false,
    status: 'idle',
    deviceAbis: const ['arm64-v8a', 'armeabi-v7a'],
    defaultManifestUrl: settings.manifestUrl,
  );

  @override
  Future<IntegrityResult> rootfsIntegrity() async =>
      const IntegrityResult(ok: true, problems: []);

  RootfsManifest _buildManifest() => RootfsManifest(
    version: '1.0.0',
    arch: 'arm64-v8a',
    criticalFiles: const [
      'share/nginx/mime.types',
      'share/mariadb/english/errmsg.sys',
    ],
    components: const [
      RootfsComponent(
        id: 'nginx-data',
        name: 'Nginx data',
        version: '1.31.11',
        url: 'https://example.com/glassweb/rootfs/nginx-data-1.31.11.tar.gz',
        sha256:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        size: 2 * 1024 * 1024,
        filename: 'nginx-data-1.31.11.tar.gz',
      ),
      RootfsComponent(
        id: 'mariadb-data',
        name: 'MariaDB data',
        version: '13.1.2-2',
        url: 'https://example.com/glassweb/rootfs/mariadb-data-13.1.2-2.tar.gz',
        sha256:
            'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        size: 6 * 1024 * 1024,
        filename: 'mariadb-data-13.1.2-2.tar.gz',
      ),
    ],
  );

  @override
  Future<RootfsManifest> rootfsFetchManifest(String url) async {
    manifest = _buildManifest();
    return manifest!;
  }

  @override
  Future<ManifestSource?> rootfsBundledManifest() async {
    if (!bundledAvailable) return null;
    return ManifestSource(manifest: _buildManifest(), url: 'asset://bundled');
  }

  @override
  Future<ManifestSource?> rootfsPickLocalMirror() async {
    return ManifestSource(
      manifest: _buildManifest(),
      url: 'content://test/tree/mirror',
    );
  }

  @override
  Future<void> rootfsInstall({String? url}) async {
    lastInstallUrl = url ?? '';
    if (installError != null) throw EngineException(installError!);
    installed = true;
    _rootfsEvents.add(
      const RootfsProgress(
        phase: 'done',
        message: 'rootfs 1.0.0 安装完成',
        percent: 100,
      ),
    );
  }

  @override
  Future<void> rootfsCancel() async {}

  @override
  Future<void> rootfsRepair() async {}

  @override
  Future<RootfsStatus> rootfsRollback() async => rootfsStatus();

  @override
  Future<List<FileEntry>> listDir(String path) async {
    final prefix = path.isEmpty ? '' : '$path/';
    final seen = <String>{};
    final entries = <FileEntry>[];
    for (final file in files.keys) {
      if (!file.startsWith(prefix)) continue;
      final rest = file.substring(prefix.length);
      if (rest.isEmpty) continue;
      final slash = rest.indexOf('/');
      final name = slash < 0 ? rest : rest.substring(0, slash);
      if (!seen.add(name)) continue;
      final isDir = slash >= 0;
      entries.add(
        FileEntry(
          name: name,
          path: '$prefix$name',
          isDir: isDir,
          size: isDir ? 0 : files[file]!.length,
          modified: DateTime(2026, 12, 25),
        ),
      );
    }
    return entries;
  }

  @override
  Future<FileContent> readTextFile(String path) async {
    final content = files[path];
    if (content == null) throw EngineException('文件不存在: $path');
    return FileContent(
      content: content,
      truncated: false,
      size: content.length,
    );
  }

  @override
  Future<void> writeTextFile(String path, String content) async {
    files[path] = content;
  }

  @override
  Future<void> createDir(String path) async {}

  @override
  Future<void> deletePath(String path) async {
    files.removeWhere((key, _) => key == path || key.startsWith('$path/'));
  }

  @override
  Future<void> renamePath(String path, String newName) async {
    final slash = path.lastIndexOf('/');
    final target = slash < 0 ? newName : '${path.substring(0, slash)}/$newName';
    files[target] = files.remove(path) ?? '';
  }

  @override
  Future<ExportResult> exportZip(String path) async =>
      ExportResult(savedTo: 'Downloads/GlassWeb/site.zip');

  @override
  Future<ExportResult?> importArchive() async => null;

  @override
  Future<TerminalResult> runTerminal(String command) async =>
      TerminalResult(stdout: 'ok', stderr: '', exitCode: 0, timedOut: false);

  @override
  Future<void> cancelTerminal() async {}

  @override
  Future<List<Site>> listSites() async => List.of(sites);

  @override
  Future<Site> addSite({
    required String name,
    required String dir,
    required int port,
    required String engine,
  }) async {
    final site = Site(
      id: 'site-${sites.length + 1}',
      name: name,
      dir: dir,
      port: port,
      engine: engine,
    );
    sites = [...sites, site];
    return site;
  }

  @override
  Future<List<Site>> removeSite(String id, {bool deleteFiles = true}) async {
    sites = sites.where((s) => s.id != id).toList();
    if (deleteFiles) {
      files.removeWhere((key, _) => key.startsWith('$id/'));
    }
    return List.of(sites);
  }

  @override
  Future<List<ProxyRoute>> listProxyRoutes() async => List.of(proxyRoutes);

  @override
  Future<ProxyRoute> addProxyRoute({
    required int port,
    required String target,
  }) async {
    final route = ProxyRoute(
      id: 'route-${proxyRoutes.length + 1}',
      port: port,
      target: target,
    );
    proxyRoutes = [...proxyRoutes, route];
    return route;
  }

  @override
  Future<List<ProxyRoute>> removeProxyRoute(String id) async {
    proxyRoutes = proxyRoutes.where((r) => r.id != id).toList();
    return List.of(proxyRoutes);
  }

  @override
  Future<void> changeMysqlPassword(String password) async {
    lastMysqlPassword = password;
  }

  @override
  Future<String> noipUpdate() async {
    if (settings.noipHostname.isEmpty ||
        settings.noipUser.isEmpty ||
        settings.noipPassword.isEmpty) {
      throw EngineException('请先在 No-IP 设置中填写主机名、用户名和密码');
    }
    return noipReply;
  }

  @override
  Stream<ServiceInfo> serviceEvents() => _serviceEvents.stream;

  @override
  Stream<LogEntry> logEvents() => _logEvents.stream;

  @override
  Stream<RootfsProgress> rootfsEvents() => _rootfsEvents.stream;
}
