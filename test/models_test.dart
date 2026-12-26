import 'package:flutter_test/flutter_test.dart';
import 'package:glassweb/core/format.dart';
import 'package:glassweb/core/models.dart';

Map<String, dynamic> _validManifest() => {
  'version': '1.0.0',
  'arch': 'arm64-v8a',
  'criticalFiles': ['bin/nginx', 'bin/php-fpm'],
  'components': [
    {
      'id': 'nginx',
      'name': 'Nginx',
      'version': '1.27.0',
      'url': 'https://example.com/nginx.tar.gz',
      'sha256': 'a' * 64,
      'size': 1024,
      'filename': 'nginx.tar.gz',
    },
    {
      'id': 'php',
      'name': 'PHP-FPM',
      'version': '8.4.0',
      'url': 'https://example.com/php.tar.gz',
      'sha256': 'b' * 64,
      'size': 2048,
    },
  ],
};

void main() {
  group('RootfsManifest', () {
    test('parses a valid manifest', () {
      final manifest = RootfsManifest.fromMap(_validManifest());
      expect(manifest.version, '1.0.0');
      expect(manifest.arch, 'arm64-v8a');
      expect(manifest.components, hasLength(2));
      expect(manifest.components[0].name, 'Nginx');
      expect(
        manifest.components[1].filename,
        'php.tar.gz',
        reason: 'filename falls back to the URL',
      );
      expect(manifest.criticalFiles, ['bin/nginx', 'bin/php-fpm']);
      expect(manifest.totalSize, 3072);
    });

    test('rejects missing version', () {
      final map = _validManifest()..remove('version');
      expect(() => RootfsManifest.fromMap(map), throwsFormatException);
    });

    test('rejects missing arch', () {
      final map = _validManifest()..remove('arch');
      expect(() => RootfsManifest.fromMap(map), throwsFormatException);
    });

    test('rejects empty components', () {
      final map = _validManifest()..['components'] = [];
      expect(() => RootfsManifest.fromMap(map), throwsFormatException);
    });

    test('rejects invalid sha256', () {
      final manifest = _validManifest();
      (manifest['components'] as List)[0]['sha256'] = 'not-a-sha';
      expect(() => RootfsManifest.fromMap(manifest), throwsFormatException);
    });

    test('rejects non-http component url', () {
      final manifest = _validManifest();
      (manifest['components'] as List)[0]['url'] = 'file:///etc/passwd';
      expect(() => RootfsManifest.fromMap(manifest), throwsFormatException);
    });

    test('rejects duplicate component ids', () {
      final manifest = _validManifest();
      (manifest['components'] as List)[1]['id'] = 'nginx';
      expect(() => RootfsManifest.fromMap(manifest), throwsFormatException);
    });

    test('rejects negative size', () {
      final manifest = _validManifest();
      (manifest['components'] as List)[0]['size'] = -1;
      expect(() => RootfsManifest.fromMap(manifest), throwsFormatException);
    });
  });

  group('ServiceInfo', () {
    test('parses engine map', () {
      final info = ServiceInfo.fromMap({
        'id': 'nginx',
        'name': 'Nginx',
        'state': 'running',
        'port': 8080,
        'pid': 4321,
        'lastError': null,
      });
      expect(info.status, ServiceStatus.running);
      expect(info.isRunning, isTrue);
      expect(info.pid, 4321);
      expect(info.lastError, isNull);
    });

    test('unknown state falls back to stopped', () {
      final info = ServiceInfo.fromMap({'id': 'php', 'state': '???'});
      expect(info.status, ServiceStatus.stopped);
    });

    test('copyWith can clear error and pid', () {
      final info = ServiceInfo.fromMap({
        'id': 'mysql',
        'name': 'MariaDB',
        'state': 'error',
        'port': 3306,
        'pid': 99,
        'lastError': 'boom',
      });
      final cleared = info.copyWith(
        status: ServiceStatus.stopped,
        clearError: true,
        clearPid: true,
      );
      expect(cleared.lastError, isNull);
      expect(cleared.pid, isNull);
      expect(cleared.status, ServiceStatus.stopped);
    });
  });

  group('RootfsProgress', () {
    test('running phases and terminal phases', () {
      const downloading = RootfsProgress(
        phase: 'downloading',
        message: 'x',
        percent: 42,
      );
      expect(downloading.isRunning, isTrue);
      expect(downloading.isTerminal, isFalse);
      expect(downloading.phaseLabel, '下载中');

      const done = RootfsProgress(phase: 'done', message: 'x');
      expect(done.isRunning, isFalse);
      expect(done.isTerminal, isTrue);

      const error = RootfsProgress(phase: 'error', message: 'x', error: 'bad');
      expect(error.isTerminal, isTrue);
    });

    test('parses engine map with numeric types', () {
      final progress = RootfsProgress.fromMap({
        'phase': 'downloading',
        'message': '下载 Nginx',
        'downloadedBytes': 100,
        'totalBytes': 200,
        'percent': 50.0,
      });
      expect(progress.percent, 50.0);
      expect(progress.totalBytes, 200);
    });
  });

  group('Settings and status parsing', () {
    test('EngineSettings defaults', () {
      final settings = EngineSettings.fromMap({});
      expect(settings.nginxPort, 8080);
      expect(settings.phpPort, 9000);
      expect(settings.mysqlPort, 3306);
      expect(settings.lanEnabled, isFalse);
      expect(settings.keepAwake, isTrue);
      expect(settings.themeMode, 'dark');
    });

    test('RootfsStatus parses installedAt', () {
      final status = RootfsStatus.fromMap({
        'installed': true,
        'installedVersion': '1.0.0',
        'installedAt': 1000,
        'canRollback': true,
        'criticalFiles': ['bin/nginx'],
      });
      expect(status.installed, isTrue);
      expect(status.canRollback, isTrue);
      expect(status.installedAt, DateTime.fromMillisecondsSinceEpoch(1000));
    });
  });

  group('formatBytes', () {
    test('formats common sizes', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(512), '512 B');
      expect(formatBytes(1024), '1.0 KB');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
      expect(formatBytes(120 * 1024 * 1024), '120 MB');
      expect(formatBytes(3 * 1024 * 1024 * 1024), '3.0 GB');
      expect(formatBytes(-5), '0 B');
    });
  });

  group('previewLine', () {
    test('returns short lines unchanged', () {
      expect(previewLine('hello'), 'hello');
      expect(previewLine('a' * 400), 'a' * 400);
    });

    test('truncates long lines with an ellipsis', () {
      expect(previewLine('abcdef', maxChars: 3), 'abc…');
    });

    test('does not split a surrogate pair at the cut point', () {
      const emoji = '😀'; // two UTF-16 code units
      expect(previewLine('ab$emoji', maxChars: 3), 'ab…');
      expect(previewLine('a$emoji', maxChars: 2), 'a…');
    });
  });

  group('PortValidator', () {
    test('accepts distinct valid ports', () {
      expect(
        PortValidator.validateAll(
          nginx: 8080,
          apache: 8081,
          php: 9000,
          mysql: 3306,
        ),
        isNull,
      );
    });

    test('rejects out of range ports', () {
      expect(
        PortValidator.validateAll(
          nginx: 80,
          apache: 8081,
          php: 9000,
          mysql: 3306,
        ),
        contains('1024–65535'),
      );
      expect(
        PortValidator.validateAll(
          nginx: 70000,
          apache: 8081,
          php: 9000,
          mysql: 3306,
        ),
        contains('1024–65535'),
      );
      expect(PortValidator.validateSingle(null, 'Nginx'), contains('数字'));
    });

    test('rejects duplicate ports', () {
      expect(
        PortValidator.validateAll(
          nginx: 8080,
          apache: 8081,
          php: 8080,
          mysql: 3306,
        ),
        contains('同一端口'),
      );
      expect(
        PortValidator.validateAll(
          nginx: 8080,
          apache: 8081,
          php: 9000,
          mysql: 9000,
        ),
        contains('同一端口'),
      );
      expect(
        PortValidator.validateAll(
          nginx: 3306,
          apache: 8081,
          php: 9000,
          mysql: 3306,
        ),
        contains('同一端口'),
      );
      expect(
        PortValidator.validateAll(
          nginx: 8080,
          apache: 8080,
          php: 9000,
          mysql: 3306,
        ),
        contains('同一端口'),
      );
    });
  });

  test('previewLine truncates long lines', () {
    final line = 'x' * 500;
    final preview = previewLine(line, maxChars: 100);
    expect(preview.length, 101);
    expect(preview.endsWith('…'), isTrue);
    expect(previewLine('short'), 'short');
  });
}
