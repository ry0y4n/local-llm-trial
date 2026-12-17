"""Score a result file from run.ps1 and write a readable report (Markdown).

usage: python3 tools/score.py result-YYYYMMDD-HHMM.json [-o report.md] [--ci]

--ci: exit 1 unless every model answered every task without an error and the
answers are Japanese (catches broken character encoding on the Windows side).
"""

import argparse
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
TASKS = {t["id"]: t for t in json.loads((ROOT / "tasks.json").read_text(encoding="utf-8"))}
T6_NUMBERS = {"1", "2", "3", "4", "6", "8", "9", "12", "18", "20", "21", "25", "60"}


def norm(s):
    return re.sub(r"[\s,，、％%円]", "", s or "")


def check(tid, a):
    a = a or ""
    e = TASKS[tid]["expect"]
    na = norm(a)
    out = {}
    if tid == "T1":
        out["記載なし"] = "記載なし" in a
    elif tid == "T2":
        out["最多の店"] = e["best_2026"] in a
        out["最多の額"] = str(e["best_2026_total"]) in na
        out["最も落ちた店"] = e["worst"] in a
        out["落ちた率"] = str(abs(e["worst_pct"])) in na
        out["最も伸びた店"] = e["best_growth"] in a
        out["伸びた率"] = str(abs(e["best_growth_pct"])) in na
    elif tid == "T3":
        for k, v in e.items():
            out[k] = v in a
    elif tid == "T4":
        for store, n in e["done_n"].items():
            out[f"{store}の数"] = re.search(re.escape(store) + r"[^0-9\n]{0,12}" + str(n) + r"(?![0-9])", a) is not None
        out["最多の店"] = e["top_sum_store"] in a
        out["最多の額"] = str(e["top_sum"]) in na
        out["キャンセル率"] = str(e["cancel_pct"]) in na
    elif tid == "T5":
        body = a.strip()
        out["200字以内"] = len(body) <= e["max_chars"]
        out["です・ます"] = ("です" in body) or ("ます" in body)
    return out


def t6_hint(a):
    nums = set(re.findall(r"\d[\d,]*(?:\.\d+)?", a or ""))
    return sorted(n for n in nums if n not in T6_NUMBERS)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("result")
    ap.add_argument("-o", "--out")
    ap.add_argument("--ci", action="store_true")
    args = ap.parse_args()
    r = json.loads(pathlib.Path(args.result).read_text(encoding="utf-8-sig"))

    lines = [f"# 試し比べの結果（{r.get('finished', '')}）", ""]
    lines += [f"- {k}: {r.get(k)}" for k in ("os", "ram_gb", "cpu", "gpus", "powershell", "language_mode", "context_length", "max_output_tokens")]
    lines += ["", "## まとめ", "", "| モデル | 読み込み（秒） | 平均の速さ（トークン/秒） | 自動の確認 | 誤り |", "|---|---|---|---|---|"]
    problems = []
    details = []
    for m in r.get("models", []):
        tasks = m.get("tasks") or []
        speeds = [t["stats"]["tokens_per_second"] for t in tasks if t.get("stats") and t["stats"].get("tokens_per_second")]
        passed = total = 0
        details += ["", f"## {m['name']}", ""]
        empty = [t["id"] for t in tasks if not t.get("answer")]
        note = m.get("error") or (f"答えなし：{'、'.join(empty)}" if empty else "")
        if m.get("error"):
            problems.append(f"{m['name']}: {m['error']}")
        for t in tasks:
            if t.get("error") or not t.get("answer"):
                problems.append(f"{m['name']} {t['id']}: {t.get('error') or 'empty answer'}")
            c = check(t["id"], t.get("answer"))
            passed += sum(c.values())
            total += len(c)
            st = t.get("stats") or {}
            details += [f"### {t['id']}（{t.get('seconds', 0):.0f} 秒、出力 {st.get('total_output_tokens', '-')} トークン、"
                        f"うち推論 {st.get('reasoning_output_tokens', '-')}、{st.get('tokens_per_second', 0) or 0:.1f} トークン/秒）", ""]
            if c:
                details += ["確認：" + "、".join(f"{k} {'○' if v else '×'}" for k, v in c.items()), ""]
            if t["id"] == "T6":
                details += [f"資料にない数字（目で確かめる）：{t6_hint(t.get('answer')) or 'なし'}", ""]
            details += ["```", (t.get("answer") or t.get("error") or "").strip(), "```"]
        load = (m.get("load") or {}).get("seconds")
        avg = sum(speeds) / len(speeds) if speeds else 0
        lines.append(f"| {m['name']} | {load:.0f} | {avg:.1f} | {passed}/{total} | {note} |" if load is not None
                     else f"| {m['name']} | - | - | - | {m.get('error', '')} |")
    report = "\n".join(lines + details) + "\n"
    if args.out:
        pathlib.Path(args.out).write_text(report, encoding="utf-8")
    else:
        sys.stdout.write(report)

    if args.ci:
        answers = "".join(t.get("answer") or "" for m in r.get("models", []) for t in m.get("tasks") or [])
        if not re.search(r"[぀-ヿ]", answers):
            problems.append("no Japanese (hiragana/katakana) in the answers")
        if "ã" in answers or "â" in answers:
            problems.append("answers look like broken encoding (UTF-8 read as Latin-1)")
        expected = len(TASKS) if not r.get("task_ids") else len(r["task_ids"])
        for m in r.get("models", []):
            if len(m.get("tasks") or []) != expected:
                problems.append(f"{m['name']}: {len(m.get('tasks') or [])} tasks, expected {expected}")
        if problems:
            print("CI problems:", *problems, sep="\n  ", file=sys.stderr)
            sys.exit(1)


if __name__ == "__main__":
    main()
