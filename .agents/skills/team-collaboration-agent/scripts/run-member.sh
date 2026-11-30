#!/usr/bin/env bash
# TCS 成员接入/状态：打印 MCP 接入命令，或在宿主终端安装 Claude Desktop bridge。
# 由仓库根 run.sh --member / --status 路由；也可直接运行。
#
#   bash run-member.sh                     # 打印接入命令（需要 TCS_AGENT_URL）
#   bash run-member.sh --desktop           # 宿主终端安装 Desktop bridge（需要 token）
#   bash run-member.sh --status            # 看配置与健康
#
# 不需要 uv、不需要仓库服务端。地址和 token 都由管理员提供，脚本不写死。
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MCP_NAME="${TCS_MCP_NAME:-tcs-prod}"
MCP_URL="${TCS_AGENT_URL:-}"
MCP_TOKEN="${TCS_AGENT_TOKEN:-}"
INSTALL_DIR="${TCS_INSTALL_DIR:-$HOME/.tcs-desktop-prod}"

MODE="member"
DESKTOP=0

usage() {
  cat <<'EOF'
用法: bash run-member.sh [--desktop|--status]

  (无参数)      打印 MCP 接入命令；需要 TCS_AGENT_URL
  --desktop     在宿主终端安装 Claude Desktop bridge；需要 TCS_AGENT_TOKEN
  --status      显示当前配置与本地健康

环境变量:
  TCS_AGENT_URL     MCP 地址（必填，由管理员提供，例如 http://<host>:8000/mcp/mcp）
  TCS_AGENT_TOKEN   你的 api token（不要写进仓库）
  TCS_MCP_NAME      客户端别名；默认 tcs-prod
  TCS_INSTALL_DIR   Desktop bridge 安装目录；默认 ~/.tcs-desktop-prod
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --desktop) DESKTOP=1 ;;
    --status) MODE="status" ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

have() { command -v "$1" >/dev/null 2>&1; }

status() {
  echo "== TCS status =="
  echo "MCP URL: ${MCP_URL:-(unset)}"
  if [ -n "$MCP_TOKEN" ]; then echo "token: set"; else echo "token: missing"; fi
  if have curl; then
    if curl -fsS --max-time 2 http://127.0.0.1:8000/api/health 2>/dev/null; then
      echo
    else
      echo "local health: not running/不可达"
    fi
  fi
  if have launchctl; then
    launchctl list | grep com.tcs.server || echo "launchd: com.tcs.server not found"
  fi
}

member() {
  if [ -z "$MCP_URL" ]; then
    cat >&2 <<'EOF'
!! 需要 MCP 地址（脚本不写死，由管理员提供），例如：
   export TCS_AGENT_URL='http://<host>:8000/mcp/mcp'
   ./run.sh --member
   或直接用成员包：bash scripts/join.sh --server http://<host>:8000
EOF
    exit 2
  fi

  echo "== TCS member 接入 =="
  echo "MCP URL: $MCP_URL"
  echo "MCP name: $MCP_NAME"
  echo
  echo "Claude Code / Codex：不需要 uv、Python、npx。"
  echo
  # 不打印 token 本身：只给出引用环境变量的命令。
  if [ -n "$MCP_TOKEN" ]; then
    echo "（已从环境变量读到 TCS_AGENT_TOKEN；下面命令不会显示 token 明文）"
  else
    echo "（未设置 TCS_AGENT_TOKEN；请先 export 你的 token，再执行下面命令）"
  fi
  echo
  echo "Claude Code:"
  printf '  export TCS_AGENT_TOKEN=%s\n' "'<你的 token>'"
  printf '  claude mcp add --transport http %s %q --header "Authorization: Bearer $TCS_AGENT_TOKEN"\n' "$MCP_NAME" "$MCP_URL"
  echo
  echo "Codex:"
  printf '  export TCS_AGENT_TOKEN=%s\n' "'<你的 token>'"
  printf '  codex mcp add %s --url %q --bearer-token-env-var TCS_AGENT_TOKEN\n' "$MCP_NAME" "$MCP_URL"
  echo
  if [ "$DESKTOP" = 1 ]; then
    [ -n "$MCP_TOKEN" ] || { echo "!! --desktop 需要 TCS_AGENT_TOKEN（不要打印 token）" >&2; exit 1; }
    echo "==> 安装 Claude Desktop bridge（宿主终端执行）"
    MCP_NAME="$MCP_NAME" MCP_URL="$MCP_URL" MCP_TOKEN="$MCP_TOKEN" \
      TCS_INSTALL_DIR="$INSTALL_DIR" \
      bash "$HERE/install.sh"
  else
    echo "Claude Desktop：在宿主终端运行"
    echo "  ./run.sh --member --desktop"
    echo "（会优先用 Node/npx；没有 Node 则用 Python 3.10+ 建独立 venv；不需要 uv）"
  fi
}

case "$MODE" in
  member) member ;;
  status) status ;;
esac
