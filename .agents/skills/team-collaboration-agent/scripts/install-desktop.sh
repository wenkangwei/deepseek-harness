#!/usr/bin/env bash
# 成员机 Claude Desktop 接入包装器：在宿主终端运行，不要在 Claude Desktop 的 Bash 沙箱里运行。
#
#   bash scripts/install-desktop.sh --url <MCP 地址>   # 交互输入 token；别名默认 tcs-prod
#   bash scripts/install-desktop.sh --url <MCP 地址> --token-file ~/.tcs-token
#   bash scripts/install-desktop.sh --url http://127.0.0.1:8001/mcp/mcp --name tcs-gray
#
# 地址必填（管理员提供）；不需要 uv；不会安装 server；不改仓库。
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$HERE/install.sh"

MCP_URL="${TCS_AGENT_URL:-}"
MCP_NAME="${TCS_MCP_NAME:-tcs-prod}"
MCP_TOKEN="${TCS_AGENT_TOKEN:-}"
TOKEN_FILE=""
INSTALL_DIR=""
BRIDGE="${TCS_BRIDGE:-auto}"

usage() {
  cat <<'EOF'
用法：bash scripts/install-desktop.sh [选项]
  --url URL            MCP 地址；必填（管理员提供，如 http://<host>:8000/mcp/mcp）
  --name NAME          客户端别名；默认 tcs-prod（灰度 tcs-gray）
  --token TOKEN        token（会进 shell 历史；推荐交互输入或 --token-file）
  --token-file PATH    从文件第一行读 token
  --install-dir DIR    桥安装目录；默认 ~/.tcs-desktop-prod
  --bridge MODE        auto|node|python；默认 auto
  -h, --help           显示帮助
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --url) MCP_URL="${2:?--url 需要值}"; shift 2 ;;
    --name) MCP_NAME="${2:?--name 需要值}"; shift 2 ;;
    --token) MCP_TOKEN="${2:?--token 需要值}"; shift 2 ;;
    --token-file) TOKEN_FILE="${2:?--token-file 需要值}"; shift 2 ;;
    --install-dir) INSTALL_DIR="${2:?--install-dir 需要值}"; shift 2 ;;
    --bridge) BRIDGE="${2:?--bridge 需要值}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[ -n "$MCP_URL" ] || {
  echo "错误：需要 MCP 地址（--url 或 TCS_AGENT_URL），由管理员提供，例如 http://<host>:8000/mcp/mcp" >&2
  exit 2
}

[ -f "$TARGET" ] || { echo "错误：缺少 $TARGET" >&2; exit 1; }

args=(bash "$TARGET" --url "$MCP_URL" --name "$MCP_NAME" --bridge "$BRIDGE")
[ -n "$INSTALL_DIR" ] && args+=(--install-dir "$INSTALL_DIR")
[ -n "$TOKEN_FILE" ] && args+=(--token-file "$TOKEN_FILE")

# token 只走环境变量，避免出现在子进程命令行里。
if [ -n "$MCP_TOKEN" ]; then
  MCP_TOKEN="$MCP_TOKEN" "${args[@]}"
else
  "${args[@]}"
fi
