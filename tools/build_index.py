"""Build the human-readable forum and question index from the same data as the app."""
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(name):
    return json.loads((ROOT / name).read_text(encoding="utf8"))


def render():
    topics = read("data/topics.json")["items"]
    sources = read("data/sources.json")["items"]
    by_id = {s["id"]: s for s in sources}
    actions = {a["id"]: a["name"] for a in read("assets/animations.json")["actions"]}
    lines = ["# 社区问题索引", "", "每个主题有稳定的英文 ID，每条答复有独立卡号。表中的编号、问答及出处与程序共用一套数据。用本地网页打开链接可定位到对应问题。", "",
             "| 类别 | 一位爱好者可能怎样问 | 进入主题的线索 | 默认互动 |", "|---|---|---|---|"]
    for topic in topics:
        card = topic["cards"][0]
        keywords = "、".join(topic["anchors"][:4])
        action = topic["actionId"]
        lines.append(f"| [{topic['title']}](../index.html#topic-{topic['id']}) | "
                     f"[{card['question']}](../index.html#entry-{card['id']}) | {keywords} | "
                     f"[{action} {actions[action]}](../actions.html#action-{action}) |")
    for topic in topics:
        lines += ["", "## " + topic["title"], "", topic["scope"], ""]
        for card in topic["cards"]:
            refs = "、".join(f"[{s} · {by_id[s]['community']}]({by_id[s]['url']})" for s in card["sourceIds"])
            action = card.get("actionId", topic["actionId"])
            lines.append(f"- [`{card['id']}` {card['question']}](../index.html#entry-{card['id']})　"
                         f"[动作 {action}](../actions.html#action-{action})　{refs}")
    lines += ["", "## 原始讨论和补充阅读", "",
              "S 号为实际社区提问的中文意译。R 号为另列的编辑参考。PTT 两篇回帖保留了楼主原问，Reddit 的问题由英文转述。采集采用目的抽样，覆盖常见混淆与实践场景，未统计各类在人群中的流行度。", ""]
    for s in sources:
        lines.append(f"- {s['id']} · {s['community']} · [{s['title']}]({s['url']})")
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    opts = argparse.ArgumentParser(description=__doc__)
    opts.add_argument("--check", action="store_true")
    target = ROOT / "docs" / "社区问题索引.md"
    content = render()
    if opts.parse_args().check:
        if not target.exists() or target.read_text(encoding="utf8") != content:
            raise SystemExit("索引与数据不同步，请运行 python tools/build_index.py")
    else:
        target.parent.mkdir(exist_ok=True)
        target.write_text(content, encoding="utf8")
