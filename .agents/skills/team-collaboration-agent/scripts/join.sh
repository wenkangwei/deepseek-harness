#!/usr/bin/env bash
# TCS 成员接入(通用): 自助注册 / 配置 MCP 连接。
#
# 不依赖本仓库、不绑定特定 agent、不写死任何客户端路径或服务器地址。
# 服务器地址由管理员随命令下发(--server 或 TCS_SERVER)。
#
#   bash join.sh --server http://<host>:8000            # 无 token 则注册,有 token 则连接
#   bash join.sh --server http://<host>:8000 signup     # 只自助注册(无 token)
#   bash join.sh --server http://<host>:8000 connect    # 只配置 MCP(需要 token)
#   TCS_SERVER=http://<host>:8000 bash join.sh          # 环境变量等价
#
# 连上之后,SOP 由服务器权威下发(resource_get("skill://agent-quickstart.md")),
# 成员机不需要安装或克隆仓库,也不需要本地 skill 文件。
set -euo pipefail

SERVER="${TCS_SERVER:-}"
TOKEN="${TCS_AGENT_TOKEN:-}"
TOKEN_FILE=""
NAME="${TCS_MCP_NAME:-tcs-prod}"
ACTION=""

usage() {
  cat <<'EOF'
用法: bash join.sh --server http://<host>:8000 [signup|connect]

  --server URL      TCS 服务器地址(无默认,由管理员提供)
  --token TOKEN     已有 token(会进 shell 历史;更推荐交互输入或 --token-file / TCS_AGENT_TOKEN)
  --token-file PATH 从文件首行读 token
  --name NAME       MCP 客户端别名(默认 tcs-prod)
  signup            只自助注册(立即开通并打印 token+密码,不连接)
  connect           只配置 MCP 连接(需要 token)
  不传子命令         无 token→自助注册后自动连接;有 token→直接连接

环境变量: TCS_SERVER / TCS_AGENT_TOKEN / TCS_MCP_NAME / TCS_EMAIL / TCS_PURPOSE
         / TCS_DISPLAY_NAME / TCS_USERNAME / TCS_DEPT / TCS_AGENT_KIND / TCS_PASSWORD
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --server) SERVER="${2:?--server 需要值}"; shift 2 ;;
    --token) TOKEN="${2:?--token 需要值}"; shift 2 ;;
    --token-file) TOKEN_FILE="${2:?--token-file 需要值}"; shift 2 ;;
    --name) NAME="${2:?--name 需要值}"; shift 2 ;;
    signup|connect) ACTION="$1"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
done

have() { command -v "$1" >/dev/null 2>&1; }

[ -n "$SERVER" ] || { echo "错误: 需要 --server http://<host>:8000 (服务器地址由管理员提供)" >&2; exit 2; }
SERVER="${SERVER%/}"
MCP_URL="$SERVER/mcp/mcp"

if [ -n "$TOKEN_FILE" ]; then
  [ -f "$TOKEN_FILE" ] || { echo "错误: 找不到 token 文件 $TOKEN_FILE" >&2; exit 1; }
  TOKEN="$(head -n 1 "$TOKEN_FILE" | tr -d '[:space:]')"
fi

# 自动决定动作: 没指定子命令时,有 token 就连,没 token 就注册(注册成功后自动连接)。
AUTO=0
if [ -z "$ACTION" ]; then
  AUTO=1
  if [ -n "$TOKEN" ]; then ACTION="connect"; else ACTION="signup"; fi
fi

signup() {
  local username="${TCS_USERNAME:-}" display="${TCS_DISPLAY_NAME:-}" email="${TCS_EMAIL:-}"
  local purpose="${TCS_PURPOSE:-}" agent_kind="${TCS_AGENT_KIND:-}" dept="${TCS_DEPT:-}"
  local password="${TCS_PASSWORD:-}"

  # 交互补全(仅在缺字段且有终端时提问;非交互场景请用环境变量)。
  if [ -t 0 ]; then
    [ -n "$username" ] || read -r -p "用户名(英文/数字,用作登录名): " username
    [ -n "$display" ]  || read -r -p "显示名: " display
    [ -n "$email" ] || read -r -p "飞书企业邮箱(必填,用于绑定飞书身份): " email
    if [ -z "$purpose" ]; then read -r -p "加入用途(可留空): " purpose || true; fi
    if [ -z "$password" ]; then
      printf '网页登录密码(可选,直接回车则由系统生成): '
      IFS= read -rs password || true
      printf '\n'
    fi
  fi
  [ -n "$username" ] || { echo "错误: 需要用户名(TCS_USERNAME)" >&2; exit 2; }
  [ -n "$display" ]  || { echo "错误: 需要显示名(TCS_DISPLAY_NAME)" >&2; exit 2; }
  [ -n "$email" ]    || { echo "错误: 需要飞书企业邮箱(TCS_EMAIL),用于绑定飞书身份和接收提醒" >&2; exit 2; }

  have python3 || { echo "错误: 需要 python3 提交注册;或手动 POST $SERVER/api/onboarding/signup" >&2; exit 1; }

  # 把新 token 经临时文件(600)回传给本脚本,供默认动作自动 connect。
  local token_file; token_file="$(mktemp)"; chmod 600 "$token_file"

  python3 - "$SERVER" "$username" "$display" "$email" "$purpose" "$agent_kind" "$dept" "$password" "$token_file" <<'PY'
import json, sys, urllib.request, urllib.error

server, username, display, email, purpose, agent_kind, dept, password, token_file = sys.argv[1:10]
email = email.strip()
if "@" not in email or " " in email:
    print(f"邮箱格式不正确: {email!r}", file=sys.stderr)
    sys.exit(2)
body = {"username": username, "display_name": display, "email": email}
if purpose.strip():
    body["purpose"] = purpose.strip()
if agent_kind.strip():
    body["agent_kind"] = agent_kind.strip().lower()
if dept.strip():
    body["dept"] = [d.strip() for d in dept.split(",") if d.strip()]
if password.strip():
    body["password"] = password.strip()

req = urllib.request.Request(
    server.rstrip("/") + "/api/onboarding/signup",
    data=json.dumps(body).encode("utf-8"),
    headers={"Content-Type": "application/json"},
    method="POST",
)
try:
    with urllib.request.urlopen(req) as r:
        data = json.load(r)
except urllib.error.HTTPError as e:
    detail = e.read().decode("utf-8", "replace")
    print(f"注册失败(HTTP {e.code}): {detail}", file=sys.stderr)
    sys.exit(1)
except urllib.error.URLError as e:
    print(f"连不上服务器 {server}: {e.reason}", file=sys.stderr)
    sys.exit(1)

tok = data.get("api_token")
pwd = data.get("password")
print("已开通成员账号:")
print(f"  申请号: {data.get('request_id')}  任务号: {data.get('task_ref')}")
print(f"  用户名: {data.get('username')}  状态: {data.get('status')}")
if tok:
    print(f"  api token: {tok}")
if pwd:
    print(f"  初始密码: {pwd}  (网页登录用,登录后可改)")
else:
    print("  登录密码: 使用你注册时自设的密码")
print("  token 遗失/轮换: 网页「个人信息」自助重置,或管理员 member_reset_token。")
if tok:
    with open(token_file, "w") as f:
        f.write(tok + "\n")
PY

  if [ -s "$token_file" ]; then
    TOKEN="$(head -n 1 "$token_file" | tr -d '[:space:]')"
  fi
  rm -f "$token_file"
}

connect() {
  if [ -z "$TOKEN" ]; then
    if [ -t 0 ]; then
      printf '粘贴你的 TCS api token(输入不回显): ' >&2
      IFS= read -rs TOKEN
      printf '\n' >&2
    fi
  fi
  [ -n "$TOKEN" ] || { echo "错误: 需要 token(--token / --token-file / TCS_AGENT_TOKEN / 交互输入)" >&2; exit 2; }

  local did=0
  # 只探测命令是否存在,不假设任何安装路径或~目录布局。
  if have claude; then
    claude mcp remove --scope user "$NAME" >/dev/null 2>&1 || true
    claude mcp add --scope user --transport http "$NAME" "$MCP_URL" \
      --header "Authorization: Bearer ${TOKEN}"
    echo ">> Claude Code/CLI: 已连接 $NAME -> $MCP_URL"
    did=1
  fi
  if have codex; then
    codex mcp remove "$NAME" >/dev/null 2>&1 || true
    codex mcp add "$NAME" --url "$MCP_URL" --bearer-token-env-var TCS_AGENT_TOKEN \
      || echo "!! Codex 注册失败,可手动按其文档添加 HTTP MCP: $MCP_URL" >&2
    # codex 在运行期读环境变量;把 token 存到 600 文件,避免每次明文粘贴/进历史。
    local store="${TCS_TOKEN_STORE:-$HOME/.tcs/agent-token}"
    mkdir -p "$(dirname "$store")"; ( umask 077; printf '%s\n' "$TOKEN" > "$store" )
    echo ">> Codex: 已注册 $NAME;token 存在 $store (600)"
    echo "   新终端运行 codex 前先: export TCS_AGENT_TOKEN=\"\$(cat $store)\""
    did=1
  fi

  if [ "$did" = 0 ]; then
    cat <<EOF
未探测到 claude / codex 客户端命令行。请在任意 MCP 客户端手动添加一个 HTTP(Streamable) server:
  name   : $NAME
  url    : $MCP_URL
  header : Authorization: Bearer <你的 token>
token 不要贴到聊天、仓库或公开日志里。添加后重启客户端即可。
EOF
  fi

  echo
  echo "连接完成后,在会话里让 agent 执行: resource_get(\"skill://agent-quickstart.md\")"
  echo "（SOP 由服务器下发,不需要安装本地 skill 文件或克隆仓库）"
  echo "网页入口: $SERVER/"
}

case "$ACTION" in
  signup)
    signup
    # 默认动作(未显式指定 signup)= 注册开通后直接连接,一条命令接入。
    if [ "$AUTO" = 1 ] && [ -n "$TOKEN" ]; then
      echo
      connect
    fi
    ;;
  connect) connect ;;
esac
