#!/usr/bin/env bash
# TCS 多身份接入:一次给 agent 配多个账号的 MCP 入口,测试时按入口名切换身份。
#
# 每个身份一个 MCP 入口 tcs-<名>。token 从 TCS_TOKEN_<名> 读,统一放
# ~/.tcs-tokens.env(600 权限、勿提交),脚本会自动 source。
#
#   bash scripts/setup-multi-identity.sh            # 配全部 TCS_TOKEN_* 身份
#   bash scripts/setup-multi-identity.sh alice bob  # 只配指定身份
#   TCS_IDENTITIES="alice bob" bash scripts/...     # 等价于上面
#   TCS_CLI=0  bash scripts/...                     # 只配 Desktop,不动 Claude Code CLI
#   TCS_DESKTOP=0 bash scripts/...                  # 只配 CLI,不动 Claude Desktop
#
# 不改服务端;不需要 uv;token 只落本地(env 文件 + 各自客户端配置),不进仓库。
set -euo pipefail

ENV_FILE="${TCS_ENV_FILE:-$HOME/.tcs-tokens.env}"

# 1) 载入本机 token(存在才 source;set -a 让文件里的赋值自动 export)
if [ -f "$ENV_FILE" ]; then
  set -a; . "$ENV_FILE"; set +a
fi

URL="${TCS_MCP_URL:-}"
BRIDGE_PY="${TCS_BRIDGE_PY:-$HOME/.tcs-desktop-prod/venv/bin/python}"
BRIDGE_STDIO="${TCS_BRIDGE_STDIO:-$HOME/.tcs-desktop-prod/tcs-stdio.py}"
DO_CLI="${TCS_CLI:-1}"
DO_DESKTOP="${TCS_DESKTOP:-1}"
CLI_SCOPE="${TCS_CLI_SCOPE:-user}"

usage() {
  cat <<'EOF'
用法:bash scripts/setup-multi-identity.sh [身份名...]
  身份名对应环境变量 TCS_TOKEN_<名>;不传则配 TCS_IDENTITIES 或全部 TCS_TOKEN_*。
  环境:TCS_MCP_URL 地址;TCS_CLI=0 跳过 CLI;TCS_DESKTOP=0 跳过 Desktop。
EOF
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
esac

[ -n "$URL" ] || {
  echo "错误:需要 TCS_MCP_URL(管理员提供的 MCP 地址,如 http://<host>:8000/mcp/mcp)" >&2
  exit 2
}

# 2) 确定身份列表
if [ "$#" -gt 0 ]; then
  IDENTITIES=("$@")
elif [ -n "${TCS_IDENTITIES:-}" ]; then
  IDENTITIES=(${TCS_IDENTITIES})
else
  IDENTITIES=()
  while IFS= read -r v; do IDENTITIES+=("${v#TCS_TOKEN_}"); done \
    < <(compgen -A variable 'TCS_TOKEN_' | sort)
fi

[ "${#IDENTITIES[@]}" -gt 0 ] || {
  echo "错误:没有身份可配(命令行传名、设 TCS_IDENTITIES,或定义 TCS_TOKEN_* )" >&2
  exit 1
}

# 3) 逐个身份配置
for name in "${IDENTITIES[@]}"; do
  [ -n "$name" ] || continue
  tvar="TCS_TOKEN_${name}"
  token="${!tvar:-}"
  [ -n "$token" ] || { echo "跳过 $name:未设置 $tvar" >&2; continue; }
  entry="tcs-${name}"

  if [ "$DO_CLI" = "1" ]; then
    if command -v claude >/dev/null 2>&1; then
      claude mcp add --scope "$CLI_SCOPE" --transport http "$entry" "$URL" \
        --header "Authorization: Bearer ${token}"
      echo ">> CLI : $entry"
    else
      echo ">> CLI : 跳过 $entry(未装 claude CLI)" >&2
    fi
  fi

  if [ "$DO_DESKTOP" = "1" ]; then
    ENTRY_NAME="$entry" ENTRY_URL="$URL" ENTRY_TOKEN="$token" \
    BRIDGE_PY="$BRIDGE_PY" BRIDGE_STDIO="$BRIDGE_STDIO" \
    python3 - <<'PY'
import json, os
name = os.environ["ENTRY_NAME"]
url = os.environ["ENTRY_URL"]
token = os.environ["ENTRY_TOKEN"]
bridge_py = os.environ["BRIDGE_PY"]
bridge_stdio = os.environ["BRIDGE_STDIO"]
cfg_paths = [
    os.path.expanduser("~/Library/Application Support/Claude-3p/claude_desktop_config.json"),
    os.path.expanduser("~/Library/Application Support/Claude/claude_desktop_config.json"),
]
for p in cfg_paths:
    if not os.path.exists(p):
        continue
    with open(p) as f:
        cfg = json.load(f)
    cfg.setdefault("mcpServers", {})[name] = {
        "command": bridge_py,
        "args": [bridge_stdio],
        "env": {"MCP_URL": url, "MCP_TOKEN": token},
    }
    with open(p, "w") as f:
        json.dump(cfg, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.chmod(p, 0o600)
    print(f">> Desktop: {name} -> {p}")
PY
  fi
done

echo
echo "完成。生效方式:"
echo "  - Claude Desktop: Cmd+Q 完全退出再打开,工具列表会出现各 tcs-<名>"
echo "  - Claude Code CLI: 新开会话(或重启)后按 mcp__tcs-<名>__* 调工具"
