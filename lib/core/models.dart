// Plain data models shared between the Flutter UI and the native engine.

enum ServiceStatus {
  stopped('stopped'),
  starting('starting'),
  running('running'),
  stopping('stopping'),
  error('error');

  const ServiceStatus(this.wire);
  final String wire;

  static ServiceStatus fromWire(String? value) {
    return ServiceStatus.values.firstWhere(
      (s) => s.wire == value,
      orElse: () => ServiceStatus.stopped,
    );
  }

  String get label => switch (this) {
    ServiceStatus.stopped => '已停止',
    ServiceStatus.starting => '启动中',
    ServiceStatus.running => '运行中',
    ServiceStatus.stopping => '停止中',
    ServiceStatus.error => '异常',
  };
}

class ServiceInfo {
  const ServiceInfo({
    required this.id,
    required this.name,
    required this.status,
    required this.port,
    this.pid,
    this.lastError,
  });

  final String id;
  final String name;
  final ServiceStatus status;
  final int? pid;
  final int port;
  final String? lastError;

  bool get isRunning => status == ServiceStatus.running;
  bool get isBusy =>
      status == ServiceStatus.starting || status == ServiceStatus.stopping;

  factory ServiceInfo.fromMap(Map<dynamic, dynamic> map) {
    return ServiceInfo(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? map['id'] as String? ?? '',
      status: ServiceStatus.fromWire(map['state'] as String?),
      port: (map['port'] as num?)?.toInt() ?? 0,
      pid: (map['pid'] as num?)?.toInt(),
      lastError: map['lastError'] as String?,
    );
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'name': name,
    'state': status.wire,
    'port': port,
    'pid': pid,
    'lastError': lastError,
  };

  ServiceInfo copyWith({
    ServiceStatus? status,
    int? port,
    int? pid,
    String? lastError,
    bool clearError = false,
    bool clearPid = false,
  }) {
    return ServiceInfo(
      id: id,
      name: name,
      status: status ?? this.status,
      port: port ?? this.port,
      pid: clearPid ? null : (pid ?? this.pid),
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

class RootfsComponent {
  const RootfsComponent({
    required this.id,
    required this.name,
    required this.version,
    required this.url,
    required this.sha256,
    required this.size,
    required this.filename,
  });

  final String id;
  final String name;
  final String version;
  final String url;
  final String sha256;
  final int size;
  final String filename;

  factory RootfsComponent.fromMap(Map<dynamic, dynamic> map) {
    final url = (map['url'] as String? ?? '').trim();
    final explicitName = (map['filename'] as String? ?? '').trim();
    final urlName = url.split('?').first.split('/').last;
    return RootfsComponent(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? map['id'] as String? ?? '',
      version: map['version'] as String? ?? '-',
      url: url,
      sha256: map['sha256'] as String? ?? '',
      size: (map['size'] as num?)?.toInt() ?? 0,
      filename: explicitName.isEmpty ? urlName : explicitName,
    );
  }
}

class RootfsManifest {
  const RootfsManifest({
    required this.version,
    required this.arch,
    required this.components,
    required this.criticalFiles,
    this.notes,
    this.minAppVersion,
  });

  final String version;
  final String arch;
  final List<RootfsComponent> components;
  final List<String> criticalFiles;
  final String? notes;
  final String? minAppVersion;

  int get totalSize => components.fold(0, (sum, c) => sum + c.size);

  /// Parses the JSON map returned by the engine. Mirrors the validation done in
  /// Kotlin (ManifestCodec) so invalid manifests are rejected on both sides.
  factory RootfsManifest.fromMap(Map<dynamic, dynamic> map) {
    final version = (map['version'] as String? ?? '').trim();
    if (version.isEmpty) throw const FormatException('manifest 缺少 version 字段');
    final arch = (map['arch'] as String? ?? '').trim();
    if (arch.isEmpty) throw const FormatException('manifest 缺少 arch 字段');
    final rawComponents = map['components'];
    if (rawComponents is! List || rawComponents.isEmpty) {
      throw const FormatException('manifest 缺少 components 数组');
    }
    final components = <RootfsComponent>[];
    final seen = <String>{};
    for (final item in rawComponents) {
      if (item is! Map) throw const FormatException('components 元素格式错误');
      final c = RootfsComponent.fromMap(item);
      if (c.id.isEmpty) throw const FormatException('组件缺少 id');
      if (!seen.add(c.id)) throw FormatException('组件 id 重复: ${c.id}');
      if (!c.url.startsWith('http://') && !c.url.startsWith('https://')) {
        throw FormatException('组件 ${c.id} 的 url 必须是 http/https 地址');
      }
      if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(c.sha256)) {
        throw FormatException('组件 ${c.id} 的 sha256 必须是 64 位十六进制');
      }
      if (c.size < 0) throw FormatException('组件 ${c.id} 的 size 无效');
      components.add(c);
    }
    final rawCritical = map['criticalFiles'];
    final critical = <String>[
      if (rawCritical is List)
        for (final item in rawCritical)
          if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
    return RootfsManifest(
      version: version,
      arch: arch,
      components: components,
      criticalFiles: critical,
      notes: (map['notes'] as String?)?.trim().isEmpty ?? true
          ? null
          : (map['notes'] as String?)?.trim(),
      minAppVersion: (map['minAppVersion'] as String?)?.trim().isEmpty ?? true
          ? null
          : (map['minAppVersion'] as String?)?.trim(),
    );
  }
}

/// A user-defined website served by Nginx or Apache on its own port.
class Site {
  const Site({
    required this.id,
    required this.name,
    required this.dir,
    required this.port,
    required this.engine,
  });

  final String id;
  final String name;
  final String dir;
  final int port;

  /// "nginx" or "apache".
  final String engine;

  factory Site.fromMap(Map<dynamic, dynamic> map) => Site(
    id: map['id'] as String? ?? '',
    name: map['name'] as String? ?? '',
    dir: map['dir'] as String? ?? '',
    port: (map['port'] as num?)?.toInt() ?? 0,
    engine: map['engine'] as String? ?? 'nginx',
  );

  Map<String, dynamic> toMap() => {
    'id': id,
    'name': name,
    'dir': dir,
    'port': port,
    'engine': engine,
  };
}

/// A local port forwarded to another host:port through Nginx.
class ProxyRoute {
  const ProxyRoute({
    required this.id,
    required this.port,
    required this.target,
  });

  final String id;
  final int port;
  final String target;

  factory ProxyRoute.fromMap(Map<dynamic, dynamic> map) => ProxyRoute(
    id: map['id'] as String? ?? '',
    port: (map['port'] as num?)?.toInt() ?? 0,
    target: map['target'] as String? ?? '',
  );

  Map<String, dynamic> toMap() => {'id': id, 'port': port, 'target': target};
}

/// A manifest together with the place it came from (http(s) URL, SAF tree URI or
/// the bundled `asset://bundled` pseudo URL).
class ManifestSource {
  const ManifestSource({required this.manifest, required this.url});

  final RootfsManifest manifest;
  final String url;
}

class RootfsProgress {
  const RootfsProgress({
    required this.phase,
    required this.message,
    this.componentId,
    this.componentName,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.percent,
    this.componentBytes = 0,
    this.componentTotal = 0,
    this.error,
  });

  final String phase;
  final String message;
  final String? componentId;
  final String? componentName;
  final int downloadedBytes;
  final int totalBytes;
  final double? percent;
  final int componentBytes;
  final int componentTotal;
  final String? error;

  bool get isRunning => const {
    'preparing',
    'downloading',
    'verifying',
    'extracting',
    'installing',
    'initializing',
  }.contains(phase);

  bool get isTerminal =>
      phase == 'done' || phase == 'error' || phase == 'cancelled';

  factory RootfsProgress.fromMap(Map<dynamic, dynamic> map) {
    return RootfsProgress(
      phase: map['phase'] as String? ?? 'idle',
      message: map['message'] as String? ?? '',
      componentId: map['componentId'] as String?,
      componentName: map['componentName'] as String?,
      downloadedBytes: (map['downloadedBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (map['totalBytes'] as num?)?.toInt() ?? 0,
      percent: (map['percent'] as num?)?.toDouble(),
      componentBytes: (map['componentBytes'] as num?)?.toInt() ?? 0,
      componentTotal: (map['componentTotal'] as num?)?.toInt() ?? 0,
      error: map['error'] as String?,
    );
  }

  String get phaseLabel => switch (phase) {
    'preparing' => '准备中',
    'downloading' => '下载中',
    'verifying' => '校验中',
    'extracting' => '解压中',
    'installing' => '启用中',
    'initializing' => '初始化中',
    'done' => '安装完成',
    'error' => '安装失败',
    'cancelled' => '已取消',
    _ => '等待中',
  };
}

class RootfsStatus {
  const RootfsStatus({
    required this.installed,
    this.installedVersion,
    this.installedAt,
    this.arch,
    this.sourceUrl,
    this.criticalFiles = const [],
    this.canRollback = false,
    this.status = 'idle',
    this.deviceAbis = const [],
    this.downloadCacheBytes = 0,
    this.defaultManifestUrl = '',
  });

  final bool installed;
  final String? installedVersion;
  final DateTime? installedAt;
  final String? arch;
  final String? sourceUrl;
  final List<String> criticalFiles;
  final bool canRollback;
  final String status;
  final List<String> deviceAbis;
  final int downloadCacheBytes;
  final String defaultManifestUrl;

  factory RootfsStatus.fromMap(Map<dynamic, dynamic> map) {
    final installedAtMs = (map['installedAt'] as num?)?.toInt();
    return RootfsStatus(
      installed: map['installed'] as bool? ?? false,
      installedVersion: map['installedVersion'] as String?,
      installedAt: installedAtMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(installedAtMs),
      arch: map['arch'] as String?,
      sourceUrl: map['sourceUrl'] as String?,
      criticalFiles:
          (map['criticalFiles'] as List?)?.whereType<String>().toList() ??
          const [],
      canRollback: map['canRollback'] as bool? ?? false,
      status: map['status'] as String? ?? 'idle',
      deviceAbis:
          (map['deviceAbis'] as List?)?.whereType<String>().toList() ??
          const [],
      downloadCacheBytes: (map['downloadCacheBytes'] as num?)?.toInt() ?? 0,
      defaultManifestUrl: map['defaultManifestUrl'] as String? ?? '',
    );
  }
}

class IntegrityResult {
  const IntegrityResult({required this.ok, required this.problems});

  final bool ok;
  final List<String> problems;

  factory IntegrityResult.fromMap(Map<dynamic, dynamic> map) {
    return IntegrityResult(
      ok: map['ok'] as bool? ?? false,
      problems:
          (map['problems'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }
}

class SystemStats {
  const SystemStats({
    required this.cpuPercent,
    required this.memoryMb,
    required this.runningCount,
  });

  final double cpuPercent;
  final double memoryMb;
  final int runningCount;

  factory SystemStats.fromMap(Map<dynamic, dynamic> map) {
    return SystemStats(
      cpuPercent: (map['cpuPercent'] as num?)?.toDouble() ?? 0,
      memoryMb: (map['memoryMb'] as num?)?.toDouble() ?? 0,
      runningCount: (map['runningCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class EngineSettings {
  const EngineSettings({
    required this.nginxPort,
    this.apachePort = 8081,
    this.ftpPort = 2121,
    this.ftpUser = 'glassweb',
    this.ftpPassword = '',
    required this.phpPort,
    required this.mysqlPort,
    required this.lanEnabled,
    required this.keepAwake,
    required this.reducedMotion,
    required this.themeMode,
    required this.manifestUrl,
    required this.mysqlRootPassword,
    this.noipHostname = '',
    this.noipUser = '',
    this.noipPassword = '',
  });

  final int nginxPort;
  final int apachePort;
  final int ftpPort;
  final String ftpUser;
  final String ftpPassword;
  final int phpPort;
  final int mysqlPort;
  final bool lanEnabled;
  final bool keepAwake;
  final bool reducedMotion;
  final String themeMode;
  final String manifestUrl;
  final String mysqlRootPassword;
  final String noipHostname;
  final String noipUser;
  final String noipPassword;

  factory EngineSettings.fromMap(Map<dynamic, dynamic> map) {
    return EngineSettings(
      nginxPort: (map['nginxPort'] as num?)?.toInt() ?? 8080,
      apachePort: (map['apachePort'] as num?)?.toInt() ?? 8081,
      ftpPort: (map['ftpPort'] as num?)?.toInt() ?? 2121,
      ftpUser: map['ftpUser'] as String? ?? 'glassweb',
      ftpPassword: map['ftpPassword'] as String? ?? '',
      phpPort: (map['phpPort'] as num?)?.toInt() ?? 9000,
      mysqlPort: (map['mysqlPort'] as num?)?.toInt() ?? 3306,
      lanEnabled: map['lanEnabled'] as bool? ?? false,
      keepAwake: map['keepAwake'] as bool? ?? true,
      reducedMotion: map['reducedMotion'] as bool? ?? false,
      themeMode: map['themeMode'] as String? ?? 'dark',
      manifestUrl: map['manifestUrl'] as String? ?? '',
      mysqlRootPassword: map['mysqlRootPassword'] as String? ?? '',
      noipHostname: map['noipHostname'] as String? ?? '',
      noipUser: map['noipUser'] as String? ?? '',
      noipPassword: map['noipPassword'] as String? ?? '',
    );
  }

  EngineSettings copyWith({
    int? nginxPort,
    int? apachePort,
    int? ftpPort,
    String? ftpUser,
    String? ftpPassword,
    int? phpPort,
    int? mysqlPort,
    bool? lanEnabled,
    bool? keepAwake,
    bool? reducedMotion,
    String? themeMode,
    String? manifestUrl,
    String? noipHostname,
    String? noipUser,
    String? noipPassword,
  }) {
    return EngineSettings(
      nginxPort: nginxPort ?? this.nginxPort,
      apachePort: apachePort ?? this.apachePort,
      ftpPort: ftpPort ?? this.ftpPort,
      ftpUser: ftpUser ?? this.ftpUser,
      ftpPassword: ftpPassword ?? this.ftpPassword,
      phpPort: phpPort ?? this.phpPort,
      mysqlPort: mysqlPort ?? this.mysqlPort,
      lanEnabled: lanEnabled ?? this.lanEnabled,
      keepAwake: keepAwake ?? this.keepAwake,
      reducedMotion: reducedMotion ?? this.reducedMotion,
      themeMode: themeMode ?? this.themeMode,
      manifestUrl: manifestUrl ?? this.manifestUrl,
      mysqlRootPassword: mysqlRootPassword,
      noipHostname: noipHostname ?? this.noipHostname,
      noipUser: noipUser ?? this.noipUser,
      noipPassword: noipPassword ?? this.noipPassword,
    );
  }
}

class LogEntry {
  const LogEntry({
    required this.service,
    required this.line,
    required this.time,
  });

  final String service;
  final String line;
  final DateTime time;

  factory LogEntry.fromMap(Map<dynamic, dynamic> map) {
    final ts = (map['ts'] as num?)?.toInt() ?? 0;
    return LogEntry(
      service: map['service'] as String? ?? '',
      line: map['line'] as String? ?? '',
      time: DateTime.fromMillisecondsSinceEpoch(
        ts == 0 ? DateTime.now().millisecondsSinceEpoch : ts,
      ),
    );
  }
}

class FileEntry {
  const FileEntry({
    required this.name,
    required this.path,
    required this.isDir,
    required this.size,
    required this.modified,
  });

  final String name;
  final String path;
  final bool isDir;
  final int size;
  final DateTime? modified;

  factory FileEntry.fromMap(Map<dynamic, dynamic> map) {
    final modifiedMs = (map['modified'] as num?)?.toInt();
    return FileEntry(
      name: map['name'] as String? ?? '',
      path: map['path'] as String? ?? '',
      isDir: map['isDir'] as bool? ?? false,
      size: (map['size'] as num?)?.toInt() ?? 0,
      modified: modifiedMs == null || modifiedMs == 0
          ? null
          : DateTime.fromMillisecondsSinceEpoch(modifiedMs),
    );
  }
}

class FileContent {
  const FileContent({
    required this.content,
    required this.truncated,
    required this.size,
  });

  final String content;
  final bool truncated;
  final int size;

  factory FileContent.fromMap(Map<dynamic, dynamic> map) {
    return FileContent(
      content: map['content'] as String? ?? '',
      truncated: map['truncated'] as bool? ?? false,
      size: (map['size'] as num?)?.toInt() ?? 0,
    );
  }
}

class ExportResult {
  const ExportResult({required this.savedTo});

  final String savedTo;

  factory ExportResult.fromMap(Map<dynamic, dynamic> map) {
    return ExportResult(savedTo: map['savedTo'] as String? ?? '');
  }
}

class TerminalResult {
  const TerminalResult({
    required this.stdout,
    required this.stderr,
    required this.exitCode,
    required this.timedOut,
  });

  final String stdout;
  final String stderr;
  final int exitCode;
  final bool timedOut;

  factory TerminalResult.fromMap(Map<dynamic, dynamic> map) {
    return TerminalResult(
      stdout: map['stdout'] as String? ?? '',
      stderr: map['stderr'] as String? ?? '',
      exitCode: (map['exitCode'] as num?)?.toInt() ?? -1,
      timedOut: map['timedOut'] as bool? ?? false,
    );
  }
}

class EngineInfo {
  const EngineInfo({
    required this.rootfsDir,
    required this.sitesDir,
    required this.logsDir,
    required this.dataDir,
    required this.abi,
    required this.abis,
    required this.appVersion,
    required this.defaultManifestUrl,
  });

  final String rootfsDir;
  final String sitesDir;
  final String logsDir;
  final String dataDir;
  final String abi;
  final List<String> abis;
  final String appVersion;
  final String defaultManifestUrl;

  factory EngineInfo.fromMap(Map<dynamic, dynamic> map) {
    return EngineInfo(
      rootfsDir: map['rootfsDir'] as String? ?? '',
      sitesDir: map['sitesDir'] as String? ?? '',
      logsDir: map['logsDir'] as String? ?? '',
      dataDir: map['dataDir'] as String? ?? '',
      abi: map['abi'] as String? ?? 'unknown',
      abis: (map['abis'] as List?)?.whereType<String>().toList() ?? const [],
      appVersion: map['appVersion'] as String? ?? '1.0.0',
      defaultManifestUrl: map['defaultManifestUrl'] as String? ?? '',
    );
  }
}

class StartAllResult {
  const StartAllResult({required this.services, required this.errors});

  final List<ServiceInfo> services;
  final List<String> errors;

  factory StartAllResult.fromMap(Map<dynamic, dynamic> map) {
    return StartAllResult(
      services:
          (map['services'] as List?)
              ?.whereType<Map>()
              .map(ServiceInfo.fromMap)
              .toList() ??
          const [],
      errors:
          (map['errors'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }
}
