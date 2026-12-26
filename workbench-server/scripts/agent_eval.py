#!/usr/bin/env python3
"""AI 管家评测：用真实口令跑一遍，检查工具选择 / 确认卡 / 关键回答词。

用法：
  WB_TOKEN=<登录 token> python3 scripts/agent_eval.py [--base http://api.workbench.example.com]
  python3 scripts/agent_eval.py --only T05,T06 --out eval/last-result.json
每条例会在服务端新建一个会话，跑完后 DELETE 清理（不污染用户会话列表）。
"""
import argparse, json, os, sys, time, urllib.request, urllib.error

BASE_DEFAULT = "http://api.workbench.example.com"
HERE = os.path.dirname(os.path.abspath(__file__))
CASES = os.path.join(HERE, "..", "eval", "agent_eval_cases.jsonl")


def api(base, token, path, method="GET", body=None, timeout=30):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, method=method)
    req.add_header("Authorization", "Bearer " + token)
    if data is not None:
        req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, timeout=timeout) as r:
        raw = r.read().decode("utf-8", "ignore")
        return json.loads(raw) if raw.strip() else {}


def resolve_context(base, token, case):
    if not case.get("contextPick"):
        return case.get("contextId")
    try:
        items = api(base, token, "/api/v1/notifications").get("data") or []
        for it in items:
            if it.get("kind") in ("mail_message", "mail_important"):
                return it.get("targetId")
    except Exception as e:  # noqa
        print("  ! contextPick failed:", e)
    return None


def run_case(base, token, case):
    result = {"id": case["id"], "prompt": case["prompt"], "tools": [], "confirms": [], "text": ""}
    body = {"message": case["prompt"], "useKnowledge": bool(case.get("useKnowledge", False))}
    if case.get("contextType"):
        body["contextType"] = case["contextType"]
        cid = resolve_context(base, token, case)
        if cid:
            body["contextId"] = cid
    req = urllib.request.Request(base + "/api/v1/agent/chat", data=json.dumps(body).encode(), method="POST")
    req.add_header("Authorization", "Bearer " + token)
    req.add_header("Content-Type", "application/json")
    req.add_header("Accept", "text/event-stream")
    session_id = None
    event = None
    try:
        with urllib.request.urlopen(req, timeout=180) as resp:
            for raw in resp:
                line = raw.decode("utf-8", "ignore").rstrip("\r\n")
                if line.startswith("event:"):
                    event = line[6:].strip()
                elif line.startswith("data:"):
                    try:
                        data = json.loads(line[5:].strip() or "{}")
                    except Exception:
                        data = {}
                    if event == "session" and data.get("id"):
                        session_id = data["id"]
                        result["sessionId"] = session_id
                    elif event == "tool" and data.get("name"):
                        result["tools"].append(data["name"])
                    elif event == "confirm.required" and data.get("tool"):
                        result["confirms"].append(data["tool"])
                    elif event == "delta":
                        result["text"] += data.get("text") or ""
                    elif event == "error":
                        result["error"] = data.get("message") or "unknown"
    except Exception as e:  # noqa
        result["error"] = str(e)
    finally:
        if session_id:
            try:
                api(base, token, "/api/v1/agent/sessions/%s" % session_id, method="DELETE", timeout=15)
            except Exception:
                pass

    failures = []
    seen = set(result["tools"]) | set(result["confirms"])
    for t in case.get("expectTools", []):
        if t not in seen:
            failures.append("未调用工具 %s" % t)
    for t in case.get("expectConfirm", []):
        if t not in result["confirms"]:
            failures.append("未出现确认卡 %s" % t)
    if case.get("expectAny"):
        low = result["text"].lower()
        if not any(k.lower() in low for k in case["expectAny"]):
            failures.append("回答中没有出现 %s" % "/".join(case["expectAny"]))
    if result.get("error"):
        failures.append("error: %s" % result["error"])
    result["failures"] = failures
    result["pass"] = not failures
    return result


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default=os.environ.get("WB_BASE", BASE_DEFAULT))
    ap.add_argument("--token", default=os.environ.get("WB_TOKEN", ""))
    ap.add_argument("--only", default="")
    ap.add_argument("--out", default="")
    args = ap.parse_args()
    if not args.token:
        print("需要 WB_TOKEN 环境变量（登录 token）", file=sys.stderr)
        sys.exit(2)
    cases = [json.loads(l) for l in open(CASES, encoding="utf-8") if l.strip()]
    if args.only:
        ids = set(args.only.split(","))
        cases = [c for c in cases if c["id"] in ids]
    results = []
    for c in cases:
        if c.get("skip"):
            print("SKIP " + c["id"] + " " + c.get("skipReason", ""))
            continue
        t0 = time.time()
        r = run_case(args.base, args.token, c)
        r["seconds"] = round(time.time() - t0, 1)
        results.append(r)
        print(("PASS " if r["pass"] else "FAIL ") + r["id"] + " (" + str(r["seconds"]) + "s) " + c["prompt"][:30]
              + ("" if r["pass"] else " :: " + "; ".join(r["failures"])))
    passed = sum(1 for r in results if r["pass"])
    print("\nRESULT %d/%d passed" % (passed, len(results)))
    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            json.dump({"at": time.strftime("%Y-%m-%d %H:%M:%S"), "passed": passed,
                       "total": len(results), "results": results}, f, ensure_ascii=False, indent=2)
    sys.exit(0 if passed == len(results) else 1)


if __name__ == "__main__":
    main()
