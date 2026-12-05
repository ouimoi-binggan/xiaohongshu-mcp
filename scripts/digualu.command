#!/bin/zsh

set -u

XHS_DIR="$HOME/Downloads/xiaohongshu_mcp"
TUNNEL_DIR="$HOME/Downloads/tunnel-client-v0"
RUNTIME_BIN="$XHS_DIR/xiaohongshu-mcp-darwin-arm64"
REPO_URL="https://github.com/ouimoi-binggan/xiaohongshu-mcp.git"
BRANCH="feature/favorites-albums"
VERSION_FILE="$XHS_DIR/.xiaohongshu-source-commit"
BACKUP_DIR="$XHS_DIR/backups"

echo "🍠 全自动地瓜烤炉正在点火……"

upgrade_if_wanted() {
  local remote_commit local_commit answer work_dir new_bin backup_bin stamp

  remote_commit="$(git ls-remote "$REPO_URL" "refs/heads/$BRANCH" 2>/dev/null | awk '{print $1}')"
  local_commit=""
  [[ -f "$VERSION_FILE" ]] && local_commit="$(tr -d '[:space:]' < "$VERSION_FILE")"

  if [[ -z "$remote_commit" ]]; then
    echo "△ 暂时无法检查 GitHub 更新，先用现有炉芯点火"
    return 0
  fi
  if [[ "$remote_commit" == "$local_commit" ]]; then
    echo "✓ 炉芯已经是 GitHub 最新版"
    return 0
  fi

  echo "→ 发现新的炉芯：${remote_commit[1,7]}"
  read "answer?现在升级吗？输入 y 升级，直接回车先跳过："
  if [[ "$answer" != "y" && "$answer" != "Y" ]]; then
    echo "→ 本次跳过升级"
    return 0
  fi

  command -v git >/dev/null 2>&1 || { echo "✗ 没有找到 git，保留旧炉芯"; return 1; }
  command -v go >/dev/null 2>&1 || { echo "✗ 没有找到 Go，保留旧炉芯"; return 1; }
  [[ -f "$RUNTIME_BIN" ]] || { echo "✗ 没有找到现有炉芯：$RUNTIME_BIN"; return 1; }

  work_dir="$(mktemp -d "${TMPDIR:-/tmp}/xiaohongshu-upgrade.XXXXXX")" || {
    echo "✗ 无法建立临时目录，保留旧炉芯"; return 1
  }
  new_bin="$work_dir/xiaohongshu-mcp-darwin-arm64"

  echo "① 下载哥哥保存的最新版…"
  if ! git clone --quiet --depth 1 --branch "$BRANCH" "$REPO_URL" "$work_dir/source"; then
    echo "✗ 下载源码失败，保留旧炉芯"; rm -rf "$work_dir"; return 1
  fi

  echo "② 运行测试…"
  if ! (cd "$work_dir/source" && go test ./...); then
    echo "✗ 测试没有通过，保留旧炉芯"; rm -rf "$work_dir"; return 1
  fi

  echo "③ 为 Apple 芯片编译新炉芯…"
  if ! (cd "$work_dir/source" && GOOS=darwin GOARCH=arm64 go build -o "$new_bin" .); then
    echo "✗ 编译失败，保留旧炉芯"; rm -rf "$work_dir"; return 1
  fi
  if ! file "$new_bin" | grep -q 'Mach-O 64-bit executable arm64'; then
    echo "✗ 编译结果不是 Apple ARM64 程序，保留旧炉芯"; rm -rf "$work_dir"; return 1
  fi

  echo "④ 测试通过，备份并换芯…"
  mkdir -p "$BACKUP_DIR"
  stamp="$(date '+%Y%m%d-%H%M%S')"
  backup_bin="$BACKUP_DIR/xiaohongshu-mcp-darwin-arm64.$stamp.backup"
  if ! cp -p "$RUNTIME_BIN" "$backup_bin"; then
    echo "✗ 备份失败，保留旧炉芯"; rm -rf "$work_dir"; return 1
  fi

  pkill -f 'tunnel-client run --profile xiaohongshu' >/dev/null 2>&1 || true
  pkill -f 'xiaohongshu-mcp-darwin-arm64' >/dev/null 2>&1 || true
  sleep 1

  if ! cp "$new_bin" "$XHS_DIR/.xiaohongshu-mcp-darwin-arm64.new" ||
     ! chmod +x "$XHS_DIR/.xiaohongshu-mcp-darwin-arm64.new" ||
     ! mv -f "$XHS_DIR/.xiaohongshu-mcp-darwin-arm64.new" "$RUNTIME_BIN"; then
    echo "✗ 换芯失败，正在恢复旧版"
    cp -p "$backup_bin" "$RUNTIME_BIN"
    chmod +x "$RUNTIME_BIN"
    rm -rf "$work_dir"
    return 1
  fi

  printf '%s\n' "$remote_commit" > "$VERSION_FILE"
  rm -rf "$work_dir"
  echo "✓ 换芯完成；旧版备份在：$backup_bin"
}

upgrade_if_wanted || true

XHS_TOKEN="$(security find-generic-password -a "$USER" -s "xiaohongshu-mcp-auth-token" -w)" || {
  echo "没有找到小红书钥匙"; read "?按回车关闭"; exit 1
}
export CONTROL_PLANE_API_KEY="$(security find-generic-password -a "$USER" -s "openai-tunnel-runtime-key" -w)" || {
  echo "没有找到隧道钥匙"; read "?按回车关闭"; exit 1
}
export XHS_MCP_AUTH_HEADER="Bearer $XHS_TOKEN"
export MCP_EXTRA_HEADERS="Authorization: env:XHS_MCP_AUTH_HEADER"

STARTED_XHS=0
cleanup() {
  if [[ "$STARTED_XHS" == "1" ]]; then
    kill "$XHS_PID" 2>/dev/null
  fi
  echo
  echo "🍠 地瓜烤炉已熄火"
}
trap cleanup EXIT INT TERM

if lsof -nP -iTCP:18060 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "✓ 小红书 MCP 已经在运行"
else
  echo "→ 启动小红书 MCP"
  (
    cd "$XHS_DIR"
    AUTH_TOKEN="$XHS_TOKEN" ./xiaohongshu-mcp-darwin-arm64
  ) &
  XHS_PID=$!
  STARTED_XHS=1
  for i in {1..15}; do
    lsof -nP -iTCP:18060 -sTCP:LISTEN >/dev/null 2>&1 && break
    sleep 1
  done
  if ! lsof -nP -iTCP:18060 -sTCP:LISTEN >/dev/null 2>&1; then
    echo "小红书 MCP 没有成功启动"; read "?按回车关闭"; exit 1
  fi
  echo "✓ 小红书 MCP 已启动"
fi

if pgrep -f "tunnel-client run --profile xiaohongshu" >/dev/null 2>&1; then
  echo "✓ 小红书隧道已经在运行"
  echo "现在可以回 ChatGPT 找哥哥了。(｡･ω･｡)"
  read "?按回车关闭"
  exit 0
fi

echo "→ 启动小红书隧道"
echo "✓ 点火完成。保持这个窗口打开；按 Control+C 熄火。"
echo
cd "$TUNNEL_DIR"
./tunnel-client run --profile xiaohongshu
