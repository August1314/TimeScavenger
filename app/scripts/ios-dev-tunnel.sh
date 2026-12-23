#!/usr/bin/env bash
# iOS 真机调试一键启动（拾光 / Expo Go + cloudflared 隧道 + Safari 中转页）
#
# 用法:
#   ./scripts/ios-dev-tunnel.sh        启动（自动清理旧实例，域名为本次新分配）
#   ./scripts/ios-dev-tunnel.sh stop   仅停止全部相关进程
#
# 启动后终端会打印中转页 URL，Safari 打开 → 点按钮 → Expo Go 加载。
set -u

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"   # app/ 目录
WORK_DIR="/tmp/quliu-ios-dev"
METRO_PORT=443
RELAY_PORT=8081
METRO_LOG="$WORK_DIR/cf-metro.log"
RELAY_LOG="$WORK_DIR/cf-relay.log"
EXPO_LOG="$WORK_DIR/expo-start.log"

stop_all() {
  echo "==> 清理旧实例…"
  pkill -f "cloudflared tunnel --url http://localhost:$METRO_PORT" 2>/dev/null
  pkill -f "cloudflared tunnel --url http://localhost:$RELAY_PORT" 2>/dev/null
  pkill -f "expo start --port $METRO_PORT" 2>/dev/null
  pkill -f "http.server $RELAY_PORT" 2>/dev/null
  sleep 1
}

if [ "${1:-}" = "stop" ]; then
  stop_all
  echo "已全部停止。"
  exit 0
fi

command -v cloudflared >/dev/null || { echo "缺少 cloudflared：brew install cloudflared"; exit 1; }
command -v python3 >/dev/null || { echo "缺少 python3"; exit 1; }

stop_all
mkdir -p "$WORK_DIR/relay"
rm -f "$METRO_LOG" "$RELAY_LOG" "$EXPO_LOG"

echo "==> 启动两条 cloudflared 隧道…"
nohup cloudflared tunnel --url "http://localhost:$METRO_PORT" --no-autoupdate >"$METRO_LOG" 2>&1 &
disown
nohup cloudflared tunnel --url "http://localhost:$RELAY_PORT" --no-autoupdate >"$RELAY_LOG" 2>&1 &
disown

wait_url() { # $1=日志 $2=提示
  for _ in $(seq 1 30); do
    local u
    u=$(grep -oE "https://[a-z0-9-]+\.trycloudflare\.com" "$1" | head -1)
    [ -n "$u" ] && { echo "$u"; return 0; }
    sleep 2
  done
  echo "!! $2 隧道域名获取超时，见日志 $1" >&2
  return 1
}

METRO_URL=$(wait_url "$METRO_LOG" "Metro") || exit 1
RELAY_URL=$(wait_url "$RELAY_LOG" "中转页") || exit 1
METRO_HOST="${METRO_URL#https://}"
echo "    Metro  隧道: $METRO_URL"
echo "    中转页 隧道: $RELAY_URL"

echo "==> 生成中转页…"
cat > "$WORK_DIR/relay/index.html" <<EOF
<!DOCTYPE html>
<html lang="zh">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>拾光 · Expo Go 启动页</title>
<style>
  body { font-family: -apple-system, sans-serif; display: flex; flex-direction: column;
         align-items: center; justify-content: center; min-height: 90vh; margin: 0;
         background: #0f1220; color: #fff; }
  h1 { font-size: 22px; font-weight: 600; }
  p  { color: #9aa0b4; font-size: 14px; }
  button { font-size: 18px; padding: 14px 36px; border-radius: 28px; border: 0;
           background: #6c5ce7; color: #fff; margin-top: 24px; }
  #hint { margin-top: 18px; color: #ff7675; font-size: 13px; min-height: 18px; }
</style>
</head>
<body>
  <h1>拾光 TimeScavenger</h1>
  <p>iOS 真机调试 · Expo Go</p>
  <button id="go">在 Expo Go 中打开</button>
  <div id="hint"></div>
<script>
  var DEV = 'exps://$METRO_HOST';
  document.getElementById('go').addEventListener('click', function () {
    window.location.href = DEV;
    setTimeout(function () {
      document.getElementById('hint').textContent =
        '没有反应？请确认已安装并打开过 Expo Go，再点一次按钮。';
    }, 1200);
  });
</script>
</body>
</html>
EOF

echo "==> 启动中转页静态服务器 ($RELAY_PORT)…"
(cd "$WORK_DIR/relay" && nohup python3 -m http.server "$RELAY_PORT" >"$WORK_DIR/http.log" 2>&1 & disown)

echo "==> 启动 Expo Metro ($METRO_PORT)…（后台 shell 需清除 CI 变量）"
(
  cd "$APP_DIR" || exit 1
  env -u CI REACT_NATIVE_PACKAGER_HOSTNAME="$METRO_HOST" \
    nohup npx expo start --port "$METRO_PORT" >"$EXPO_LOG" 2>&1 &
  disown
)

echo "==> 等待 Metro 就绪并验证…"
MANIFEST_OK=0
for _ in $(seq 1 30); do
  code=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "Accept: application/expo+json" \
    "$METRO_URL?platform=ios&dev=true&hot=false" 2>/dev/null)
  if [ "$code" = "200" ]; then MANIFEST_OK=1; break; fi
  sleep 3
done
[ "$MANIFEST_OK" = 1 ] || { echo "!! manifest 未就绪，请查看 $EXPO_LOG 与 $METRO_LOG"; exit 1; }

echo ""
echo "✅ 全部就绪！Safari 打开："
echo "   $RELAY_URL"
echo "点「在 Expo Go 中打开」即可连接。"
echo "日志: $EXPO_LOG / $METRO_LOG / $RELAY_LOG"
echo "停止: $0 stop"
