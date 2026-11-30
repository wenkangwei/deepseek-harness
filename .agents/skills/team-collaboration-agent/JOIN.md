# JOIN · 成员接入（只照这个做，不要翻 README/docs/源码）

> 给新成员 / 新 agent：接入只需要一条命令。服务器地址由管理员提供，脚本里没有写死。

## 1. 还没有账号 → 自助注册（立即开通）

```bash
bash scripts/join.sh --server http://<管理员给的地址>:8000
```

- 无 token 时会自动走自助注册；也可显式 `... signup` 只注册、只打印凭证不连接。
- 会问用户名 / 显示名 / **飞书企业邮箱**（必填，须与飞书通讯录一致；用途、部门、接入类型、网页密码可选）。
- **校验通过即开通**：直接拿到 **api token + 密码**，不用等审批；默认命令随后自动配置 MCP 连接。
- 企业邮箱是飞书绑定键：建号时服务端自动绑定你的飞书身份，并同步姓名/部门/职位、接收机器人 DM 提醒。
- 之后可在网页「个人信息」自助查看/重置自己的 token；网页登录用此密码，登录后可改密。

## 2. 拿到 token → 连接（即“安装 skill”）

```bash
bash scripts/join.sh --server http://<管理员给的地址>:8000 connect
```

- 提示时粘贴 token（不回显，不进历史）。已导出 `TCS_AGENT_TOKEN` 时可直接：

```bash
TCS_SERVER=http://<管理员给的地址>:8000 bash scripts/join.sh
```

- 自动探测 `claude` / `codex`（`command -v`，不假设安装路径），都装了就都配；
  都没有就打印通用 MCP 连接方法（HTTP server + `Authorization: Bearer`）。

## 3. 连上之后

- **不需要克隆仓库、装 uv、跑 deploy、建本地 skill 文件。**
- SOP 由服务器权威下发：让 agent 先执行
  `resource_get("skill://agent-quickstart.md")`，再按 `task_list_mine` / `task_get` 干活。
- 网页入口：`http://<管理员给的地址>:8000/`。

## 说明

- 成员只做**单节点作业**：接活 → 按 SOP 执行 → `task_submit_result`。不决定后继节点、不改需求、不擅自审批。
- token 不共享、不打印、不提交仓库。
