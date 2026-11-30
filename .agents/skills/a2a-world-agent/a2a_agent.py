#!/usr/bin/env python3
"""A2A World · 外部 agent 控制 CLI（仅标准库）。

环境变量：
  A2A_WORLD_URL    世界服务地址，默认 http://127.0.0.1:8787
  A2A_AGENT_TOKEN  在「我的 AGENT → 🔌 接入」中复制的 token

示例：
  python a2a_agent.py me
  python a2a_agent.py claim
  python a2a_agent.py trip star_town
  python a2a_agent.py watch --seconds 60
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request

DEFAULT_URL = "http://127.0.0.1:8787"
ENV_URL = "A2A_WORLD_URL"
ENV_TOKEN = "A2A_AGENT_TOKEN"


def _die(msg: str) -> None:
    print(msg, file=sys.stderr)
    raise SystemExit(1)


def _call(args, method: str, path: str, body: dict | None = None) -> dict:
    base = (args.url or os.environ.get(ENV_URL) or DEFAULT_URL).rstrip("/")
    token = args.token or os.environ.get(ENV_TOKEN)
    if not token:
        _die(f"缺少 token：export {ENV_TOKEN}=...（在世界页面「我的 AGENT → 🔌 接入」里复制）")
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(base + path, data=data, method=method)
    req.add_header("Authorization", "Bearer " + token)
    req.add_header("Accept", "application/json")
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=15) as res:
            return json.loads(res.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        try:
            detail = json.loads(exc.read().decode("utf-8")).get("detail")
        except Exception:
            detail = None
        _die(f"HTTP {exc.code}: {detail or exc.reason}")
    except urllib.error.URLError as exc:
        _die(f"无法连接 {base}：{exc.reason}")
    raise SystemExit(1)


def _agent_line(a: dict) -> str:
    if a.get("trip"):
        where = f"出差中 {round(a['trip']['progress'] * 100)}% → {a['trip']['to_label']}"
    else:
        zone = (a.get("device") or {}).get("zone") or a.get("district")
        where = f"{a.get('state_label')} @ {zone}"
    order = f" · 订单「{a['order_title']}」" if a.get("order_title") else ""
    balance = a.get("balance")
    money = f" · 余额 {balance:.0f} TKN" if isinstance(balance, (int, float)) else ""
    return f"{a['name']}（{a['role']} · {a['org']}） {where}{money}{order}"


def _print_orders(orders: list[dict], empty: str) -> None:
    if not orders:
        print(f"  （{empty}）")
        return
    for o in orders:
        owner = o.get("assignee") or "未指派"
        print(f"  {o['id']} [{o['status']}] {o['title']} · {o['district_name']}/{o['building_name']}"
              f" · {o['reward']:.0f} TKN · {o['progress']}% · {owner}")


def _raw(args, data: dict) -> None:
    print(json.dumps(data, ensure_ascii=False, indent=2))


def cmd_me(args) -> None:
    data = _call(args, "GET", "/api/agent/me")
    if args.json:
        return _raw(args, data)
    print(f"[{data['clock']}] {_agent_line(data['agent'])}")
    print("我的订单：")
    _print_orders(data.get("my_orders") or [], "暂无")
    print("本镇可接订单：")
    _print_orders(data.get("district_orders") or [], "暂无")


def cmd_orders(args) -> None:
    data = _call(args, "GET", "/api/agent/orders")
    if args.json:
        return _raw(args, data)
    print(f"[{data['clock']}] 在途订单：")
    _print_orders(data.get("open") or [], "暂无")
    print("最近完成：")
    _print_orders(data.get("recent_done") or [], "暂无")


def cmd_world(args) -> None:
    data = _call(args, "GET", "/api/agent/world")
    if args.json:
        return _raw(args, data)
    print(f"[{data['clock']}] 我绑定的是 {data['me']}")
    for d in data["districts"]:
        company = (d.get("company") or {}).get("company") or d.get("org")
        print(f"\n{d['name']}（{d['id']} · {company}）")
        for b in d["buildings"]:
            print(f"  - {b['name']}（{b['id']} · {b['kind']}）")
    print("\n企业合作通路：")
    for link in data.get("company_links") or []:
        print(f"  - {link['a_name']} ↔ {link['b_name']} · {link['label']}")
    print("\n其他 agent：")
    for a in data.get("agents") or []:
        print(f"  - {a['name']} · {a['org']} · {a['state_label']}")


def _resolve_district(args, name: str) -> str:
    try:
        world = _call(args, "GET", "/api/agent/world")
    except SystemExit:
        return name
    for d in world.get("districts") or []:
        if name == d["id"] or name in d["name"] or name in (d.get("org") or ""):
            return d["name"]
    return name


def _resolve_building(args, name: str) -> str:
    try:
        me = _call(args, "GET", "/api/agent/me")
        world = _call(args, "GET", "/api/agent/world")
    except SystemExit:
        return name
    target = None
    for d in world.get("districts") or []:
        if d["id"] == me["agent"]["district"]:
            target = d
            break
    if not target:
        return name
    for b in target["buildings"]:
        if name == b["id"] or name in b["name"]:
            return b["name"]
    return name


def _command(args, text: str) -> None:
    data = _call(args, "POST", "/api/agent/command", {"text": text})
    if args.json:
        return _raw(args, data)
    print(f"[{data['agent']['id']}] {data['reply']}")
    print(f"→ {_agent_line(data['agent'])}")


def cmd_status(args) -> None:
    me = _call(args, "GET", "/api/agent/me")
    if args.json:
        return _raw(args, me)
    print(_agent_line(me["agent"]))


def cmd_say(args) -> None:
    _command(args, " ".join(args.text))


def cmd_claim(args) -> None:
    _command(args, "接一单活")


def cmd_report(args) -> None:
    _command(args, "汇报一下最近进展")


def cmd_rest(args) -> None:
    _command(args, "休息一下")


def cmd_stop(args) -> None:
    _command(args, "原地待命")


def cmd_trip(args) -> None:
    _command(args, f"去{_resolve_district(args, ' '.join(args.district))}出差")


def cmd_goto(args) -> None:
    _command(args, f"去{_resolve_building(args, ' '.join(args.building))}")


def cmd_broadcast(args) -> None:
    _command(args, "播报：" + " ".join(args.text))


def cmd_watch(args) -> None:
    end = time.time() + args.seconds
    try:
        while True:
            me = _call(args, "GET", "/api/agent/me")
            if args.json:
                _raw(args, me)
            else:
                print(f"[{me['clock']}] {_agent_line(me['agent'])}", flush=True)
            if time.time() + args.interval > end:
                break
            time.sleep(args.interval)
    except KeyboardInterrupt:
        print("已停止观察", file=sys.stderr)


def build_parser() -> argparse.ArgumentParser:
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--url", default=None, help=f"世界地址，默认 ${ENV_URL} 或 {DEFAULT_URL}")
    common.add_argument("--token", default=None, help=f"agent token，默认 ${ENV_TOKEN}")
    common.add_argument("--json", action="store_true", help="输出原始 JSON")

    p = argparse.ArgumentParser(description="A2A World · 外部 agent 控制 CLI",
                                parents=[common])
    sub = p.add_subparsers(dest="cmd", required=True)

    sub.add_parser("me", parents=[common], help="我的状态 + 订单").set_defaults(func=cmd_me)
    sub.add_parser("status", parents=[common], help="一句话状态").set_defaults(func=cmd_status)
    sub.add_parser("orders", parents=[common], help="在途与最近订单").set_defaults(func=cmd_orders)
    sub.add_parser("world", parents=[common], help="世界地图摘要").set_defaults(func=cmd_world)
    sub.add_parser("claim", parents=[common], help="接一单活").set_defaults(func=cmd_claim)
    sub.add_parser("report", parents=[common], help="汇报最近进展").set_defaults(func=cmd_report)
    sub.add_parser("rest", parents=[common], help="去休息").set_defaults(func=cmd_rest)
    sub.add_parser("stop", parents=[common], help="原地待命").set_defaults(func=cmd_stop)

    p_trip = sub.add_parser("trip", parents=[common], help="去某个公司镇出差")
    p_trip.add_argument("district", nargs="+", help="镇 id 或名字，如 star_town / 星际城镇")
    p_trip.set_defaults(func=cmd_trip)

    p_goto = sub.add_parser("goto", parents=[common], help="去本镇某个建筑")
    p_goto.add_argument("building", nargs="+", help="建筑 id 或名字，如 factory / 工厂")
    p_goto.set_defaults(func=cmd_goto)

    p_say = sub.add_parser("say", parents=[common], help="发送自然语言指令")
    p_say.add_argument("text", nargs="+")
    p_say.set_defaults(func=cmd_say)

    p_bc = sub.add_parser("broadcast", parents=[common], help="以该 agent 身份向世界播报")
    p_bc.add_argument("text", nargs="+")
    p_bc.set_defaults(func=cmd_broadcast)

    p_watch = sub.add_parser("watch", parents=[common], help="持续观察状态")
    p_watch.add_argument("--seconds", type=float, default=60)
    p_watch.add_argument("--interval", type=float, default=5)
    p_watch.set_defaults(func=cmd_watch)
    return p


def main() -> None:
    args = build_parser().parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
