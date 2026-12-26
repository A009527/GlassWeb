<?php
header('Content-Type: text/html; charset=utf-8');
$db = '未检测';
$dbDetail = '';
mysqli_report(MYSQLI_REPORT_OFF);
if (function_exists('mysqli_connect')) {
    $conn = @mysqli_connect(
        getenv('GLASSWEB_DB_HOST') ?: '127.0.0.1',
        getenv('GLASSWEB_DB_USER') ?: 'root',
        getenv('GLASSWEB_DB_PASS') ?: '',
        '',
        (int) (getenv('GLASSWEB_DB_PORT') ?: 3306)
    );
    if ($conn) {
        $db = '已连接';
        $res = @mysqli_query($conn, 'SELECT VERSION() AS v');
        if ($res && ($row = mysqli_fetch_assoc($res))) {
            $dbDetail = $row['v'];
        }
        mysqli_close($conn);
    } else {
        $db = '连接失败';
    }
}
?><!DOCTYPE html>
<!-- glassweb:builtin-webface v1 -->
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="dark">
<title>GlassWeb WebFace</title>
<style>
  *, *::before, *::after { box-sizing: border-box; }
  html { -webkit-text-size-adjust: 100%; text-size-adjust: 100%; }
  body { margin: 0; min-height: 100vh; min-height: 100dvh; padding: 16px; display: flex; align-items: center; justify-content: center;
         font-family: system-ui, -apple-system, "Segoe UI", Roboto, "PingFang SC", "Microsoft YaHei", sans-serif;
         background: radial-gradient(circle at 15% 15%, #4f46e5 0, transparent 52%), radial-gradient(circle at 85% 78%, #06b6d4 0, transparent 52%), #0b1026;
         color: #f8fafc; }
  .wrap { width: 100%; max-width: 520px; }
  .card { padding: clamp(16px, 5vw, 26px); border-radius: clamp(18px, 5vw, 28px); background: rgba(255,255,255,.09);
          border: 1px solid rgba(255,255,255,.2); backdrop-filter: blur(20px); -webkit-backdrop-filter: blur(20px);
          box-shadow: 0 24px 60px rgba(0,0,0,.35); margin-bottom: 14px; }
  h1 { margin: 0 0 4px; font-size: clamp(20px, 5.6vw, 26px); }
  p.sub { margin: 0 0 14px; font-size: clamp(12px, 3.5vw, 14px); color: #cbd5f5; }
  a.tool { display: flex; align-items: center; justify-content: space-between; padding: 12px 14px; margin-top: 8px;
           border-radius: 14px; background: rgba(255,255,255,.07); border: 1px solid rgba(255,255,255,.16);
           color: #e0e7ff; text-decoration: none; font-size: clamp(13px, 3.6vw, 15px); font-weight: 600; }
  a.tool span.tag { font-size: 11px; font-weight: 500; color: #a5b4fc; }
  .ok { color: #6ee7b7; } .bad { color: #fca5a5; }
  dl { display: grid; grid-template-columns: minmax(62px, auto) minmax(0, 1fr); gap: 6px 12px; margin: 0; font-size: clamp(12px, 3.5vw, 14px); }
  dt { color: #a5b4fc; } dd { margin: 0; overflow-wrap: anywhere; }
</style>
</head>
<body>
  <main class="wrap">
    <section class="card">
      <h1>GlassWeb WebFace</h1>
      <p class="sub">本机 Web 服务导航页</p>
      <dl>
        <dt>PHP</dt><dd><?= htmlspecialchars(PHP_VERSION) ?></dd>
        <dt>Server</dt><dd><?= htmlspecialchars($_SERVER['SERVER_SOFTWARE'] ?? 'unknown') ?></dd>
        <dt>MariaDB</dt><dd class="<?= $db === '已连接' ? 'ok' : 'bad' ?>"><?= htmlspecialchars($db . ($dbDetail !== '' ? ' · ' . $dbDetail : '')) ?></dd>
      </dl>
    </section>
    <section class="card">
      <a class="tool" href="/">默认站点 <span class="tag">/</span></a>
      <a class="tool" href="/phpmyadmin/">PhpMyAdmin <span class="tag">/phpmyadmin/</span></a>
      <a class="tool" href="/adminer.php">Adminer <span class="tag">/adminer.php</span></a>
      <a class="tool" href="/webface.php">WebFace <span class="tag">/webface.php</span></a>
    </section>
  </main>
</body>
</html>
