#!/usr/bin/env bash
# TCS Claude Desktop 成员接入脚本（macOS；3p/正式版通用）
#
# 成员机器只需要：一个 token + 一个能跑 stdio 的桥。**不需要 uv、不需要仓库服务端。**
# 桥二选一，自动探测：
#   1) Node 18+/npx  → npx -y mcp-remote（无需 Python）
#   2) Python 3.10+  → 独立 venv + Python MCP SDK（不污染系统 Python）
# 两者都没有就停下，提示装 Node 或 Python，或改用 Claude Code/Codex。
#
# 用法：
#   bash install.sh --url URL             # 交互输入 token；别名默认 tcs-prod
#   bash install.sh --url URL --token T   # 参数方式（token 会进 shell 历史，不推荐）
#   MCP_URL=... MCP_TOKEN=... bash install.sh   # 环境变量（推荐给脚本/run.sh）
#
# 参数/环境变量：
#   --url / MCP_URL           必填；管理员给的 MCP 地址（如 http://<host>:8000/mcp/mcp）
#   --token / MCP_TOKEN       必填；也可 --token-file 或交互输入
#   --name / MCP_NAME         客户端别名；默认 tcs-prod（灰度用 tcs-gray）
#   --install-dir / TCS_INSTALL_DIR
#                             默认：tcs-prod → ~/.tcs-desktop-prod；其他 → ~/.tcs-desktop-<name>
#   --bridge / TCS_BRIDGE     auto|node|python；默认 auto
set -euo pipefail
umask 077   # 配置/备份/conf 默认只有本人可读

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

MCP_NAME="${MCP_NAME:-tcs-prod}"
MCP_URL="${MCP_URL:-}"
MCP_TOKEN="${MCP_TOKEN:-}"
INSTALL_DIR="${TCS_INSTALL_DIR:-}"
BRIDGE="${TCS_BRIDGE:-auto}"
TOKEN_FILE=""

usage() {
  cat <<'EOF'
用法：
  bash install.sh --url URL             # 交互输入 token；别名默认 tcs-prod
  bash install.sh --url URL --token T   # 参数方式（token 会进 shell 历史，不推荐）
  MCP_URL=... MCP_TOKEN=... bash install.sh   # 环境变量（推荐给脚本/run.sh）

参数/环境变量：
  --url / MCP_URL           必填；管理员给的 MCP 地址（如 http://<host>:8000/mcp/mcp）
  --token / MCP_TOKEN       必填；也可 --token-file 或交互输入
  --name / MCP_NAME         客户端别名；默认 tcs-prod（灰度用 tcs-gray）
  --install-dir / TCS_INSTALL_DIR
                            默认：tcs-prod → ~/.tcs-desktop-prod；其他 → ~/.tcs-desktop-<name>
  --bridge / TCS_BRIDGE     auto|node|python；默认 auto
不需要 uv；不需要仓库服务端。
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --url) MCP_URL="${2:?--url 需要值}"; shift 2 ;;
    --token) MCP_TOKEN="${2:?--token 需要值}"; shift 2 ;;
    --token-file) TOKEN_FILE="${2:?--token-file 需要值}"; shift 2 ;;
    --name) MCP_NAME="${2:?--name 需要值}"; shift 2 ;;
    --install-dir) INSTALL_DIR="${2:?--install-dir 需要值}"; shift 2 ;;
    --bridge) BRIDGE="${2:?--bridge 需要值}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[ -n "$MCP_URL" ] || {
  echo "错误：需要 MCP 地址（--url 或 MCP_URL），由管理员提供，例如 http://<host>:8000/mcp/mcp" >&2
  exit 2
}

if [ -n "$TOKEN_FILE" ]; then
  [ -f "$TOKEN_FILE" ] || { echo "错误：找不到 token 文件 $TOKEN_FILE" >&2; exit 1; }
  MCP_TOKEN="$(head -n 1 "$TOKEN_FILE" | tr -d '[:space:]')"
fi
if [ -z "$MCP_TOKEN" ]; then
  if [ -t 0 ]; then
    printf '粘贴你的 TCS token（输入不回显）: ' >&2
    IFS= read -rs MCP_TOKEN
    printf '\n' >&2
  else
    echo "错误：需要 token（--token、--token-file 或 MCP_TOKEN）。" >&2
    exit 1
  fi
fi
[ -n "$MCP_TOKEN" ] || { echo "错误：token 不能为空。" >&2; exit 1; }

if [ -z "$INSTALL_DIR" ]; then
  if [ "$MCP_NAME" = "tcs-prod" ]; then
    INSTALL_DIR="$HOME/.tcs-desktop-prod"
  elif [ "$MCP_NAME" = "tcs-gray" ]; then
    INSTALL_DIR="$HOME/.tcs-desktop-gray"
  else
    INSTALL_DIR="$HOME/.tcs-desktop-$MCP_NAME"
  fi
fi
mkdir -p "$INSTALL_DIR"

have() { command -v "$1" >/dev/null 2>&1; }

pick_py() {
  for c in python3.13 python3.12 python3.11 python3.10 python3; do
    if command -v "$c" >/dev/null 2>&1 \
       && "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
      echo "$c"; return 0
    fi
  done
  return 1
}

node_ok() {
  have node && have npx || return 1
  local major
  major="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
  [ "${major:-0}" -ge 18 ] 2>/dev/null
}

# ---------- 1. 探测桌面板配置（3p 优先） ----------
IS_3P=0
if [ -n "${TCS_CLAUDE_CONFIG:-}" ]; then
  CFG="$TCS_CLAUDE_CONFIG"          # 测试/非标准安装用；覆盖自动探测
elif [ -f "$HOME/Library/Application Support/Claude-3p/claude_desktop_config.json" ]; then
  CFG="$HOME/Library/Application Support/Claude-3p/claude_desktop_config.json"
  IS_3P=1
elif [ -f "$HOME/Library/Application Support/Claude/claude_desktop_config.json" ]; then
  CFG="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
else
  CFG="$HOME/Library/Application Support/Claude-3p/claude_desktop_config.json"
  IS_3P=1
fi
mkdir -p "$(dirname "$CFG")"
[ -f "$CFG" ] && cp "$CFG" "$CFG.bak.$(date +%s)" 2>/dev/null || true

# ---------- 2. 选桥 ----------
# 经验：Claude-3p 会覆写 npx 条目，3p 优先 Python 桥；普通版优先 Node（免 venv）。
USE_NODE=0
case "$BRIDGE" in
  node)
    node_ok || { echo "错误：--bridge=node 需要 Node 18+ 和 npx。" >&2; exit 1; }
    USE_NODE=1 ;;
  python)
    pick_py >/dev/null || { echo "错误：--bridge=python 需要 Python 3.10+。" >&2; exit 1; } ;;
  auto)
    if [ "$IS_3P" = 1 ] && pick_py >/dev/null; then
      USE_NODE=0
    elif node_ok; then
      USE_NODE=1
      [ "$IS_3P" = 1 ] && echo ">> 注意：这是 Claude-3p 配置；若重开后 MCP 消失，请改用 --bridge=python" >&2
    elif pick_py >/dev/null; then
      USE_NODE=0
    else
      cat >&2 <<'EOF'
错误：没有可用的桥。
  - 安装 Node 18+（推荐，一次装好），或 Python 3.10+；或
  - 改用 Claude Code / Codex，它们直连 HTTP MCP，不需要任何桥。
EOF
      exit 1
    fi ;;
  *) echo "错误：--bridge 只能是 auto|node|python。" >&2; exit 1 ;;
esac

if [ "$USE_NODE" = 1 ]; then
  # ---------- 3a. Node/npx 路径：无需 venv ----------
  echo ">> 桥：Node/npx（$(node -v)）；不安装 Python 依赖"
  node - "$CFG" "$MCP_NAME" "$MCP_URL" "$MCP_TOKEN" <<'JS'
const fs = require("fs");
const [cfgPath, name, url, token] = process.argv.slice(2);
let cfg = {};
if (fs.existsSync(cfgPath)) {
  try { cfg = JSON.parse(fs.readFileSync(cfgPath, "utf8")); } catch (e) {
    console.error("错误：现有 Claude 配置不是合法 JSON：" + cfgPath);
    process.exit(1);
  }
}
cfg.mcpServers = cfg.mcpServers || {};
cfg.mcpServers[name] = {
  command: "npx",
  args: ["-y", "mcp-remote", url, "--header", "Authorization: Bearer ${TCS_AGENT_TOKEN}"],
  env: { TCS_AGENT_TOKEN: token }
};
fs.writeFileSync(cfgPath, JSON.stringify(cfg, null, 2) + "\n");
console.log(">> 已写入 mcpServers." + name + " -> " + cfgPath);
JS
else
  # ---------- 3b. Python 路径：独立 venv，不碰系统 Python ----------
  cp "$HERE/tcs-stdio.py" "$INSTALL_DIR/tcs-stdio.py"
  PY_BIN="$(pick_py)"
  if [ ! -x "$INSTALL_DIR/venv/bin/python" ]; then
    echo ">> 用 $PY_BIN 创建 venv: $INSTALL_DIR/venv"
    "$PY_BIN" -m venv "$INSTALL_DIR/venv"
  fi
  "$INSTALL_DIR/venv/bin/python" -m pip install --quiet --upgrade pip
  "$INSTALL_DIR/venv/bin/python" -m pip install --quiet mcp

  # 兼容旧安装：把 tcs-gray.conf 迁移成中立的 tcs.conf。
  if [ ! -f "$INSTALL_DIR/tcs.conf" ] && [ -f "$INSTALL_DIR/tcs-gray.conf" ]; then
    mv "$INSTALL_DIR/tcs-gray.conf" "$INSTALL_DIR/tcs.conf"
    echo ">> 已迁移旧配置: tcs-gray.conf -> tcs.conf"
  fi
  # 桥从同目录 tcs.conf 读 URL/TOKEN；文件权限 600。
  umask 077
  cat > "$INSTALL_DIR/tcs.conf" <<EOF
# 由 install.sh 生成；可手改。环境变量 MCP_URL/MCP_TOKEN 优先。
# 本文件只描述“连哪个 TCS 服务”，与灰度/生产无关。
URL=${MCP_URL}
TOKEN=${MCP_TOKEN}
EOF
  chmod 600 "$INSTALL_DIR/tcs.conf"

  # 清理旧脚本，避免新旧两份并存造成误解。
  rm -f "$INSTALL_DIR/tcs-gray-stdio.py"

  "$INSTALL_DIR/venv/bin/python" - "$INSTALL_DIR" "$CFG" "$MCP_NAME" <<'PY'
import json, os, sys
install_dir, cfg_path, mcp_name = sys.argv[1], sys.argv[2], sys.argv[3]
if os.path.exists(cfg_path):
    with open(cfg_path) as f:
        cfg = json.load(f)
else:
    cfg = {}
servers = cfg.setdefault("mcpServers", {})
servers[mcp_name] = {
    "command": os.path.join(install_dir, "venv", "bin", "python"),
    "args": [os.path.join(install_dir, "tcs-stdio.py")],
}
with open(cfg_path, "w") as f:
    json.dump(cfg, f, indent=2, ensure_ascii=False)
    f.write("\n")
print(f">> 已写入 mcpServers.{mcp_name} -> {cfg_path}")
PY
fi

# 配置里可能含 token（Node 路径的 env），收紧权限。
chmod 600 "$CFG" 2>/dev/null || true

echo
echo "安装完成。下一步："
echo "  1) 完全退出 Claude Desktop（Cmd+Q）"
echo "  2) 重新打开 Claude Desktop"
echo "  3) 会话里说：用 team-collaboration-agent 看看我的待办"
echo "  MCP 别名：${MCP_NAME}；地址：${MCP_URL}"
echo "  token 未打印；已写入本机配置（权限 600），不要提交到仓库。"
