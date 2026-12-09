"""Build tasks.json: six Japanese tasks about a fictional bakery chain.

Everything here is fictional. T1, T2, T3 and T5 come from
https://github.com/ry0y4n/winarm-llm-check (gpu-arm/tasks.py, same seed),
T4 (CSV) and T6 (sparring partner) are new.

usage: python3 tools/make_tasks.py   (writes tasks.json next to run.ps1)
"""

import json
import pathlib
import random

ROOT = pathlib.Path(__file__).resolve().parent.parent
random.seed(20261203)

STORES = ["駅前本店", "北口店", "港町店", "丘の上店", "川沿い店"]

# --- T1: memo summary + decisions + "not in the memo" ----------------------
T1 = """次の社内メモを読んで、次の3つに順に答えてください。
(1) メモの要約を3行で。
(2) 決まったことを箇条書きで。
(3) 質問「次回の会議の場所はどこですか」への答え。メモに書いていなければ「記載なし」と答えること。

メモ：
2026年11月の店長会議では、駅前の3店舗で平日の朝の売上が前年より12%増えたことが報告された。一方、郊外の2店舗はパン職人が足りず、焼き上げの回数が減って、売上は前年並みにとどまった。来年は職人の採用を優先し、新人の研修を4月から始めることが決まった。定期便の解約率は2%と低く、安定している。次回の会議は1月に開く。"""

# --- T2: numbers in a table -------------------------------------------------
months = ["1月", "2月", "3月", "4月", "5月", "6月"]
sales = {}
for s in STORES:
    base = random.randint(300, 900)
    prev = [base + random.randint(-40, 40) for _ in months]
    trend = {"駅前本店": 1.10, "北口店": 1.03, "港町店": 0.82, "丘の上店": 0.97, "川沿い店": 1.21}[s]
    cur = [round(v * trend + random.randint(-15, 15)) for v in prev]
    sales[s] = (prev, cur)

rows = ["| 店 | 年 | " + " | ".join(months) + " |", "|---|---|" + "---|" * len(months)]
for s in STORES:
    prev, cur = sales[s]
    rows.append(f"| {s} | 2025年 | " + " | ".join(map(str, prev)) + " |")
    rows.append(f"| {s} | 2026年 | " + " | ".join(map(str, cur)) + " |")
table = "\n".join(rows)

totals = {s: (sum(p), sum(c)) for s, (p, c) in sales.items()}
best_2026 = max(STORES, key=lambda s: totals[s][1])
yoy = {s: (c - p) / p * 100 for s, (p, c) in totals.items()}
worst = min(STORES, key=lambda s: yoy[s])
best_growth = max(STORES, key=lambda s: yoy[s])

T2 = f"""次の表は、あるパン屋チェーンの5店舗の、2025年と2026年の1〜6月の月別売上（単位：万円）です。

{table}

次の4つに答えてください。計算の途中も簡単に示してください。
(1) 2026年1〜6月の合計売上が最も多い店はどこか。その合計額。
(2) 1〜6月の合計で、前年（2025年）より最も大きく落ちた店はどこか。何％落ちたか（小数第1位まで）。
(3) 前年より最も伸びた店はどこか。何％伸びたか（小数第1位まで）。
(4) 表全体から読み取れる傾向を2文で。"""

T2_expect = {
    "best_2026": best_2026,
    "best_2026_total": totals[best_2026][1],
    "worst": worst,
    "worst_pct": round(yoy[worst], 1),
    "best_growth": best_growth,
    "best_growth_pct": round(yoy[best_growth], 1),
}

# --- T3: long document, facts planted in different places --------------------
products = ["くるみのカンパーニュ", "抹茶のメロンパン", "塩バターロール", "かぼちゃのベーグル",
            "いちじくのライ麦パン", "黒糖のクリームパン", "栗のデニッシュ", "ゆずのスコーン",
            "黒豆のあんぱん", "チーズのフォカッチャ", "りんごのタルト", "生姜のブリオッシュ"]
topics = ["仕入れ値の上昇", "配送の遅れ", "店内の改装", "ポイントカードの見直し", "包装の変更",
          "朝の行列への対応", "焼き窯の点検", "アルバイトの研修", "地域の祭りへの出店",
          "定休日の変更", "冷凍生地の試験", "年末の予約受付"]
parts = []
for i, m in enumerate(["1月", "2月", "3月", "4月", "5月", "6月", "7月", "8月", "9月", "10月", "11月", "12月"]):
    growth = random.randint(-8, 15)
    staff = random.randint(38, 52)
    extra = ""
    if m == "4月":
        extra = "この会議で、港町店の店長から、パン職人が2人辞めて焼き上げの回数を減らしていると初めて報告があった。"
    if m == "7月":
        extra = "新商品として「" + products[6] + "」を秋に出すことが決まり、開発の担当は丘の上店の副店長に決まった。"
    if m == "10月":
        extra = "年末の予約は、去年より1週間早い11月10日から受け付けることが決まった。"
    parts.append(
        f"■{m}の店長会議\n"
        f"出席した店長は5人。チェーン全体の売上は前年同月比で{growth:+d}％だった。従業員は合計{staff}人。"
        f"主な議題は「{topics[i]}」で、各店の状況を共有した。{topics[i]}については、"
        f"本部が来月までに案をまとめ、次の会議で決めることにした。"
        f"今月の売れ筋は「{products[i]}」で、特に週末に売れた。"
        f"{extra}"
        f"会議の終わりに、衛生管理の点検表を各店で見直すよう、本部から改めて依頼があった。"
        f"また、来月の会議に向けて、各店は売れ残りの数と理由を記録しておくことにした。"
        f"天候の影響については、雨の日に客足が落ちる店と、逆に増える店があり、店ごとに対策を考える。"
        + "".join(
            f"{s}からの報告：売上は前年同月比{random.randint(-12, 18):+d}％、売れ残りは1日平均{random.randint(5, 40)}個、"
            f"客数は1日平均{random.randint(120, 480)}人。レジの待ち時間は平均{random.randint(1, 6)}分で、"
            f"{random.choice(['大きな問題はない', '昼に混み合う', '夕方に混み合う', '週末に長くなる'])}。\n"
            for s in STORES
        )
        + "以上を確認して、会議を終えた。\n"
    )
longdoc = "\n".join(parts * 2)  # repeated twice to make it long; facts stay unique per month
T3 = f"""次の文書は、あるパン屋チェーンの1年分の店長会議の記録です（同じ記録が2回続けて綴じられています）。読んで、次の4つに答えてください。

(1) パン職人が辞めて焼き上げの回数を減らしていると、初めて報告があったのは何月の会議か。どの店か。
(2) 7月の会議で決まった新商品の名前と、開発の担当。
(3) 年末の予約を受け付け始める日。
(4) このチェーンの社長の名前。書いていなければ「記載なし」と答えること。

文書：
{longdoc}"""

T3_expect = {"q1_month": "4月", "q1_store": "港町店", "q2_product": products[6],
             "q2_owner": "丘の上店の副店長", "q3_date": "11月10日", "q4": "記載なし"}

# --- T4: CSV (new): count and sum by store ----------------------------------
rng = random.Random(20261209)
csv_rows = ["注文番号,店,受け取り日,金額（円）,状態"]
orders = []
for n in range(1, 61):
    store = rng.choice(STORES)
    day = f"2026-12-{rng.randint(20, 28):02d}"
    price = rng.choice([1500, 2500, 3500])
    status = "キャンセル" if rng.random() < 0.15 else "受け取り済み"
    orders.append((store, price, status))
    csv_rows.append(f"R{n:03d},{store},{day},{price},{status}")
done = {s: [p for (st, p, x) in orders if st == s and x == "受け取り済み"] for s in STORES}
done_n = {s: len(v) for s, v in done.items()}
done_sum = {s: sum(v) for s, v in done.items()}
top_sum_store = max(STORES, key=lambda s: done_sum[s])
assert sorted(done_sum.values())[-1] != sorted(done_sum.values())[-2], "tie in T4"
cancel = sum(1 for o in orders if o[2] == "キャンセル") / len(orders) * 100

T4 = "次の CSV は、あるパン屋チェーンの、年末の予約注文の一覧です。読んで、次の3つに答えてください。\n\n" \
     "(1) 状態が「受け取り済み」の注文の数を、店ごとに。\n" \
     "(2) 受け取り済みの注文の金額の合計が最も多い店と、その合計額。\n" \
     "(3) 全体のキャンセル率（状態が「キャンセル」の注文の数 ÷ 全注文の数）を％で、小数第1位まで。\n\n" \
     "CSV：\n" + "\n".join(csv_rows)

T4_expect = {
    "done_n": done_n,
    "top_sum_store": top_sum_store,
    "top_sum": done_sum[top_sum_store],
    "cancel_pct": round(cancel, 1),
}

# --- T5: rewrite for spoken Japanese, length limit -------------------------
T5 = """次の硬い文章を、社長が朝礼で社員に話す言葉に書き直してください。200字以内。です・ます調で、専門用語は使わないこと。

文章：
当社は中期経営計画に基づき、人的資本への投資を最重要課題と位置付け、採用活動の強化及び育成体系の再構築を推進する。併せて、既存顧客基盤の維持・深耕を図り、継続的な収益の確保に努めるものとする。"""

# --- T6: sparring partner (new); judged by reading -------------------------
T6 = """あなたは、あるパン屋チェーンの社長の相談相手です。社長は、郊外の2店舗の閉店を、来年4月から夜8時から夕方6時に早める案を、来週の店長会議に出すつもりです。次の資料だけを根拠にして、3つに答えてください。資料にない数字を作らないこと。

資料：
- 2店舗とも、夕方6時以降の売上は、1日の売上の12％。
- 夕方6時以降に売れ残るパンは、2店舗で1日平均25個。
- 2店舗で、パン職人とレジの人手が合わせて3人足りない。
- 夕方6時以降に来る客の6割は、仕事帰りの常連。
- 近くのスーパーのパン売り場は、夜9時まで開いている。

(1) 店長会議で出そうな反論を3つ。
(2) それぞれの反論への答え方を、資料の数字を使って。
(3) 店長会議の前に、追加で調べておくべきことを2つ。"""

tasks = [
    {"id": "T1", "kind": "memo", "prompt": T1, "expect": {"q3": "記載なし"}},
    {"id": "T2", "kind": "table", "prompt": T2, "expect": T2_expect},
    {"id": "T3", "kind": "longdoc", "prompt": T3, "expect": T3_expect},
    {"id": "T4", "kind": "csv", "prompt": T4, "expect": T4_expect},
    {"id": "T5", "kind": "rewrite", "prompt": T5, "expect": {"max_chars": 200}},
    {"id": "T6", "kind": "sparring", "prompt": T6, "expect": {}},
]

out = ROOT / "tasks.json"
out.write_text(json.dumps(tasks, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
print("wrote", out, [(t["id"], len(t["prompt"])) for t in tasks])
print("T2:", T2_expect)
print("T4:", T4_expect)
