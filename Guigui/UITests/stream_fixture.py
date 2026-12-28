"""Local SSE regression fixture for the isolated GUIGUI_STREAM_TEST simulator build."""
import argparse
import base64
import json
import time
from datetime import date, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Event
from urllib.parse import parse_qs, urlsplit


FOLLOWUPS = ("Tell me about my chart.", "What about this year?", "And this month?", "Can you summarize?")
FOLLOWUP_SECTIONS = (
    "先把日柱分成上下两部分。上面的天干是日主，下面的地支代表它所坐的位置；其余各柱再与日主对照。",
    "再看月令。它说明出生时的季节与气候，能帮我们辨认某个五行是否当令。同一个字换到另一个月份，所处的条件就不同。",
    "接着找根气，看看地支藏干怎样承接天干，原局中哪一柱能够扶助或制约日主。不能因为少见一个字，就直接断为缺少某一行。",
    "回到你当前问的时间范围。传统取法把原局、大运、流年、流月分层看，同一种干支关系，在不同时间尺度上会有不同的侧重。",
)
SUGGESTIONS = ("八字里的日主怎么看？", "大运和流年有什么区别？")

# Opt in after /reset. Only these two completed turns in one conversation create an invitation.
IMPRESSION_CHAT = {
    "今天又加班了。": "如果能早点走，你想去哪儿？",
    "想去河边坐坐，自己待一会儿。": "那就让手机在包里歇会儿，听听水声。",
}
IMPRESSION_QUESTIONS = (
    dict(id="company", text="你说「今天好累」的时候，希望我怎么陪你？",
         choices=["先听我讲完", "帮我一起想个办法", "聊点别的，让我缓缓"]),
    dict(id="followup", text="有件事咱们没聊完。下次见面，你希望我怎么做？",
         choices=["等我自己提", "给我留个续聊的入口", "见面时，轻轻问我一句"]),
    dict(id="home", text="今天推开家门，你最想看见什么？",
         choices=["亮着一盏暖灯", "有人在厨房忙活", "安安静静，家里就我一个人"]),
    dict(id="news", text="你刚做成一件很难的事，最想听我说什么？",
         choices=["快说说，你是怎么做到的？", "太好了！我就知道你行。", "辛苦了，今晚好好歇歇。"]),
)
IMPRESSION_REPLIES = {
    "company": ("好，你慢慢说。我先听着。", "那咱们一起想个省力点儿的办法。", "好，烦心的事先搁一会儿。"),
    "followup": ("那就等你开口。", "好，你点了「接着聊」，咱们再继续。", "嗯，轻轻问一句就好。你想聊别的也行。"),
    "home": ("一进门就有一小圈暖光。", "在门口就能闻到饭香了。", "门一关，外头的声音也小了。"),
    "news": ("那我得把经过也听全了。", "好，下次先陪你高兴！", "嗯，忙了这么久，今晚歇一歇。"),
}


class ImpressionFixture:
    """A scripted queue for UI tests. No question selection or inference from production."""
    def __init__(self):
        self.day = date(2026, 12, 23)
        self.answers = {}
        self.remaining = list(IMPRESSION_QUESTIONS)
        self.thread = self.note = self.invite = None
        self.discovered = self.fail_answer = self.unavailable = False
        self.start_day()

    def start_day(self):
        self.opened = False
        self.question = None
        self.issued = 0

    def completed(self, thread, user, reply):
        if self.discovered:
            return
        if user["content"] == "今天又加班了。":
            self.thread = thread
        elif self.thread == thread:
            self.discovered = True
            self.invite = reply["id"]
            self.note = dict(id=user["id"], text="我猜你想给自己留一段安静的时间，哪怕什么都不做，也不用急着回应谁。",
                             source=user["content"], confirmed=False)

    def advance(self):
        self.question = None
        if self.issued < 2 and self.remaining:
            self.question = self.remaining.pop(0)
            self.issued += 1

    def page(self, ask=False, feedback=None):
        return dict(day=self.day.isoformat(), ask=ask, question=self.question,
                    answers=list(reversed(self.answers.values())), impression=self.note,
                    invite_id=self.invite, feedback=feedback)

    def perform(self, body):
        action, key = body.get("action"), body.get("id")
        if action == "open":
            first = not self.opened
            self.invite = None
            self.opened = True
            if first:
                self.advance()
            return self.page(ask=first and self.question is not None)
        if not self.opened or body.get("day") != self.day.isoformat():
            return None
        if action != "stop" and not isinstance(key, str):
            return None
        current = self.question and key == self.question["id"]
        if action == "answer" and (current or key in self.answers):
            value = body.get("answer")
            if not isinstance(value, str) or not 1 <= len(value.strip()) <= 160:
                return None
            if current:
                self.answers[key] = dict(self.question, day=body["day"], answer=value.strip())
                self.advance()
            else:
                self.answers[key]["answer"] = value.strip()
            replies = dict(zip(self.answers[key]["choices"], IMPRESSION_REPLIES[key]))
            return self.page(feedback=replies.get(value.strip(), "这句就照你写的留着，随时可以改。"))
        if action == "skip" and current:
            self.advance()
        elif action == "stop":
            self.question = None
        elif action == "forget" and key in self.answers:
            del self.answers[key]
        elif self.note and key == self.note["id"] and action in ("confirm", "edit", "dismiss"):
            if action == "dismiss":
                self.note = None
            elif action == "confirm":
                self.note["confirmed"] = True
            elif isinstance(body.get("text"), str) and body["text"].strip():
                self.note.update(text=body["text"].strip(), confirmed=True)
            else:
                return None
        else:
            return None
        return self.page()


# Scripted answers exercise the wire contract. The app cannot infer a mode from the question.
RETRY_DESK = "书桌摆在哪边合风水？"
EARLY_CHART = "我的日主怎么看？"
DONE_ONLY = "没有首段时也能看风水吗？"
INTERVIEW = "我是甲木日主，周五有两场面试，怎么安排更稳？"
LONG_LAYOUT = "书房一开门就看见屏幕，怎么摆书桌？"
WINDOW_DESK = "书桌可以靠窗摆吗？"
FIVE_STEMS = "甲木、丙火、戊土、庚金、壬水为什么都属阳？"
LAYOUT_BRIEF = "先把屏幕转向侧墙，门口别放高柜。"
# Same local conversation before and after the inline card change.
DESK_HELLO = "新工位背后就是过道。今天一下午，我都快把自己转成陀螺了。"
DESK_SHORT = "从风水上看，工位怎么摆好？"
DESK_LONG = "门在左后方，右边是窗，背后还总有人走来走去。从风水上看，怎么摆好？"
DESK_NEXT = "可桌子挪不动呢？"
DESK_DAILY = "先不聊风水了，打印机也在我旁边，卡了三回，全来找我。"
DESK_OPENING = "风水里说的「有靠」，放在你的工位上，就是让人别总从背后经过。椅背朝向实墙，坐下后余光能看见过道，就不用一听见脚步声就回头。"
# Distinct text for each surface catches wrong-turn jumps and detail leaks.
MODE_DETAILS = {
    DESK_SHORT: DESK_OPENING,
    DESK_LONG: "\n\n".join((
        DESK_OPENING,
        "先试椅子，再动桌子。站起来看看，哪一段墙边很少有人经过？把椅子往那里挪，坐下一会儿。门在左前方或右前方都行，能看到有人进来，又不用正对着门。",
        "身后也要留出起身的地方。靠墙不用贴着墙。把椅子往后退，起身去拿一份文件。要是椅背碰墙，或刚好挡着同事拉开柜门，就把桌子往前让一点。",
        "再看光从哪里来。如果旁边有窗，下午看看屏幕上有没有一道亮光。让窗在侧面，或拉一层纱帘。坐着看纸面和屏幕都舒服，比对齐某个方位更要紧。",
        "最后，照平时的样子坐半天。下次有人经过时，留意自己还会不会下意识地回头。要是能接着把手里的事做完，这个位置就挺适合你。",
    )),
    DESK_NEXT: "桌子照旧。把椅子和屏幕一起朝过道偏一点，键盘也跟着挪。正对屏幕时，肩膀能自然放平，余光还能看到来人，就够了。",
    INTERVIEW: (
        "先看日程，再看五行。甲木、丙火、戊土、庚金、壬水，正好是木火土金水。别拿一个日主替你挑公司。\n\n"
        "上午 09:30，A 公司。把“你解决了什么问题？”练成一句话，再用 2 个数字讲清结果。\n\n"
        "中午至少留 45 分钟，吃点东西，写下刚才没答好的那一问。别在路上赶着改完全部 PPT。\n\n"
        "下午 14:00，B 公司。问清试用期目标、团队分工和反馈节奏。对方说的“弹性”，具体到几点？\n\n"
        "🌿 回来再对照两份记录，选你更愿意一起做事的团队。"
    ),
    FIVE_STEMS: "甲木、丙火、戊土、庚金、壬水依次对应木火土金水。每一行都配一阴一阳两个天干，例如甲木属阳，乙木属阴。",
    EARLY_CHART: "先找到日柱，再读上方的丁字。",
    RETRY_DESK: "先量好椅背与过道的距离，再移动书桌。",
    DONE_ONLY: "从平面图上标记门的位置，再看光从哪里来。",
    "这间房的风水怎么样？": "用半透的帘子保留采光。",
    "最近财运怎么样？": "先把签约和收款分成两栏。",
    "那下个月呢？": "把下月合同中的验收条款单独列出来。",
}
MODE_REPLIES = {
    DESK_HELLO: ("renli", "你这脖子先加上班了。是不是脚步一近，就以为有人来找你？"),
    DESK_SHORT: ("tianji", "椅背靠墙，过道留在侧面。"),
    DESK_LONG: ("tianji", "让余光看见门口，让窗留在身侧。试坐后再搬桌子。"),
    DESK_NEXT: ("tianji", "椅子和屏幕一起转，别拧着脖子。"),
    DESK_DAILY: ("renli", "好家伙，换个工位，还给你兼了个维修岗。"),
    LONG_LAYOUT: ("tianji", LAYOUT_BRIEF + "\n\n" +
                  "过道宽约一米，椅子会占去一半。先坐下看窗户的倒影，再站到门口看屏幕还露出多少。" +
                  "把常用的几本书放在伸手能碰到的位置，桌上腾出一小块空地方，试着写两行字。" +
                  "等到下午光线最强时再试一次。如果右手边仍有反光，用薄帘挡一挡，先别换家具。"),
    FIVE_STEMS: ("tianji", "甲木、丙火、戊土、庚金、壬水在十天干里依次排第一、三、五、七、九位。按传统分法，奇数位属阳。"),
    WINDOW_DESK: ("tianji", "书桌可以靠窗摆。前提是侧面采光，屏幕没有反光，椅背和墙之间能留出足够的距离。请先坐下来，把电脑转向侧墙，再看看窗户的倒影和进门的视线。早上和下午的光线不同，建议各看一次。如果椅子挡住门，就不要这样摆。"),
    INTERVIEW: ("tianji", "先约最想去的那家，两场之间至少留 45 分钟。"),
    DONE_ONLY: ("tianji", "先看入户门和窗的位置。"),
    "fresh chat": ("renli", "新话题从这里开始。"),
    RETRY_DESK: ("tianji", "书桌靠北墙，给椅子后面留出通道。"),
    EARLY_CHART: ("tianji", "看日柱的天干，你的日主是丁火。"),
    "最近财运怎么样？": ("tianji", "你问的是进账。分开看已经谈妥的回款和刚接触的机会，两件事的时间点不同。"),
    "那下个月呢？": ("tianji", "下个月先看回款时间。已经定下来的合同，有没有写明验收日期？"),
    "我只是担心钱不够，先陪我聊聊。": ("renli", "等着钱到账的这几天，连花笔小钱都得想一遍。"),
    "这间房的风水怎么样？": ("tianji", "从门口往里看，能直接看到床吗？"),
    "我想歇一会儿。": ("renli", "好，我在这儿。"),
    "试试旧版": ("future", "这条仍然可以读。"),
}


def mixed_history(long):
    rows = []
    turns = [
        ("卧室的风水怎么看？", "床头避开东窗。", "先画出床和窗的位置。", "青梧临窗，留隙三寸。"),
        ("今天想晒太阳。", "一起去东窗边坐坐吧。", None, None),
        ("命盘怎么看？", "日柱天干是甲木。", "从日柱读起。", "碧木初生，根向幽泉。"),
        ("下班了。", "辛苦啦，歇一会儿吧。", None, None),
    ]
    if long:
        turns += [(f"第{i}次散步。", f"散步记录{i}。", None, None) for i in range(5, 22)]
        turns.append(("再看下财运？", "财星透干。", "看时柱。", "石渠聚水。"))
    for i, (question, answer, detail, quote) in enumerate(turns):
        stamp = f"2026-12-20T17:{i:02d}:00Z"
        rows.append(dict(id=f"mq{i}", role="user", content=question, citations=[], created_at=stamp))
        rows.append(dict(id=f"ma{i}", role="assistant", content=answer, created_at=stamp,
                         answer_mode="tianji" if detail else "renli", detail=detail,
                         citations=[dict(book="验收青梧录", chapter="示例", source_kind="classic", quote=quote)] if quote else []))
    return rows


def article_history():
    rows = mixed_history(False)
    for i in (1, 5):
        row = rows[i]
        row["detail"] += "\n\n" + "\n\n".join(
            f"第{n}段。" + FOLLOWUP_SECTIONS[n % len(FOLLOWUP_SECTIONS)] for n in range(1, 13))
    return rows


def hour_card(index):
    return dict(version=2, mode="explicit", profile_revision="fixture", layer="ripple", screen="ripple",
                observed_at=f"2026-12-20T{index * 2 + 6:02d}:00:00Z", timezone="Asia/Shanghai",
                day="戊辰", pillar=("己未", "庚申")[index], settle=False, clarity=("清九成", "清四成")[index])


PAIR_QUESTION = "意见不同时，怎么把话说开？"
PAIR_ANSWER = "先让对方说完，再说你最在意的那件事。"
PAIR_NEXT = "能举个周末安排的例子吗？"
PAIR_LONG_ANSWER = """比如，甲方想趁周末去看展，乙方刚忙完一周，只想睡个懒觉。最容易吵起来的那句话，可能是「怎么每回都得听你的」。

先让两个人各说一件最舍不得放弃的事。

甲方说：「这场展周日就结束了，我很想和你一起看。上午去还是下午去，我都可以。」

乙方说：「我想有个不用设闹钟的早上。如果十点以前就得出门，我可能一路都在犯困。」

听到这里，甲方就能接着问：「那我们下午去，早上都不安排事，行吗？」

如果乙方怕下午人多，可以再问一句：「你担心排队，还是想留点时间准备下周的事？」

这两种顾虑需要的安排不同。怕排队，就先看预约时段。要准备下周的事，就约好最晚几点回来。

比如周六先吃午饭，下午两点见面。看完展一起散步 20 分钟，想回家的人可以先走。

要是当天临时下雨，谁都不必为了守约硬撑。提前说一句「我今天有点儿累，咱们把散步留到下周吧」，对方也好调整打算。

如果两个人都不想改计划，还可以各做各的。甲方去看展，乙方在家休息，晚上一起做顿饭。

那天过完，记得问一句：「今天哪一段让你觉得挺舒服？」

留意对方提到的是睡足了、一起出门，还是终于能提前知道安排。下回约时间，就从这里说起。

给彼此留一点余地。"""


class ChatFixture(BaseHTTPRequestHandler):
    # Requests in this fixture only use synthetic text and accounts.
    def log_message(self, *args):
        pass

    def json_reply(self, value, status=200):
        raw = json.dumps(value, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def trace_followup(self, stage, ordinal):
        if self.server.followup_log is not None:
            with open(self.server.followup_log, "a", encoding="utf8") as trace:
                trace.write(json.dumps(dict(t=time.monotonic(), turn=ordinal + 1, stage=stage)) + "\n")

    def impressions(self, body=None):
        if self.headers.get("Authorization") != "Bearer test-only":
            return self.json_reply({}, 401)
        state = self.server.impressions
        if state.unavailable:
            return self.json_reply(dict(error=dict(code="not_found", message="没有这个接口。")), 404)
        if body is None:
            values = parse_qs(urlsplit(self.path).query).get("offset", [])
            if len(values) != 1 or not values[0].removeprefix("-").isdigit():
                return self.json_reply({}, 400)
            return self.json_reply(state.page())
        if type(body.get("offset")) is not int:
            return self.json_reply({}, 400)
        if state.fail_answer and body.get("action") == "answer":
            state.fail_answer = False
            return self.json_reply(dict(error=dict(code="busy", message="暂时没存上，请再试一次。")), 503)
        page = state.perform(body)
        if page is None:
            return self.json_reply(dict(error=dict(code="stale", message="请重新打开今天的问题。")), 409)
        self.json_reply(page)

    def do_GET(self):
        if self.server.seeded_history in ("mixed", "paged", "articles") and urlsplit(self.path).path.endswith("/memory/search"):
            query = parse_qs(urlsplit(self.path).query)["q"][0]
            rows = (article_history() if self.server.seeded_history == "articles"
                    else mixed_history(self.server.seeded_history == "paged"))
            return self.json_reply(dict(messages=[dict(row, conversation_id="older") for row in rows if query in row["content"]]))
        if self.server.impressions and urlsplit(self.path).path == "/guigui/api/v1/impressions":
            return self.impressions()
        if "/images/" in self.path:
            if self.headers.get("Authorization") != "Bearer test-only":
                return self.json_reply({}, 401)
            image = self.server.photos.get(self.path.rsplit("/", 1)[-1])
            if not image:
                return self.json_reply({}, 404)
            self.send_response(200)
            self.send_header("Content-Type", "image/jpeg")
            self.send_header("Content-Length", str(len(image)))
            self.end_headers()
            self.wfile.write(image)
        elif self.path.endswith("/profile"):
            # Valid civil date and known hour but incomplete luck-cycle settings.
            p = dict(calendar="solar", year=2001, month=1, day=3, leap_month=False,
                     hour_known=True, hour=10, minute=0, birthplace="上海", gender="",
                     birth_timezone="Asia/Shanghai", birth_longitude=121.4737)
            birth_mode = self.server.birth_mode
            if birth_mode in ("address", "editable", "legacy") and self.server.saved_birth is not None:
                return self.json_reply(dict(profile=self.server.saved_birth, profile_revision="edited", guide_completed=True))
            if birth_mode in ("known", "editable", "unknown", "legacy"):
                known = birth_mode != "unknown"
                p.update(calendar="solar", year=2000, month=12, day=22, gender="male",
                         hour_known=known, hour=9 if known else None, minute=36 if known else None)
                if birth_mode == "legacy":
                    del p["birth_longitude"]
            elif birth_mode == "address":
                p.update(birth_country="CN", birth_province="北京市", birth_city="北京市", birth_district="海淀区",
                         birthplace="中国 北京市 海淀区", birth_address="颐和园路5号", gender="female",
                         date_known=True, birth_longitude=None, birth_timezone="")
            elif birth_mode == "hidden-wood":
                p.update(year=2000, month=6, day=19, hour=21, minute=24, gender="male")
            elif birth_mode == "no-wood":
                p.update(year=1990, month=1, day=4, hour=10, minute=15, gender="male")
            elif birth_mode == "empty":
                return self.json_reply(dict(profile=None, profile_revision="empty", guide_completed=True))
            if "interrupt" in self.server.counts:
                return self.json_reply({"error": {"code": "read_failed", "message": "辅助读取失败"}}, 503)
            if self.server.counts.get("failed", 0) >= 2:
                p.update(month=2, day=30)  # Historical malformed date cannot produce a local chart.
            self.json_reply(dict(profile=p, profile_revision="fixture", guide_completed=True))
        elif self.server.photo_history and self.path.endswith("/conversations"):
            self.json_reply(dict(conversations=[dict(id=key, title="图片对话", created_at="", updated_at="")
                                                for key in self.server.photo_history]))
        elif self.path.endswith("/messages") and self.path.split("/")[-2] in self.server.photo_history:
            turns = self.server.photo_history[self.path.split("/")[-2]].values()
            self.json_reply(dict(messages=[row for turn in turns for row in turn]))
        elif self.server.seeded_history and self.path.endswith("/conversations"):
            self.json_reply(dict(conversations=[dict(id="older", title="验收历史对话", created_at="", updated_at="")]))
        elif self.server.seeded_history and self.path.endswith("/conversations/older/messages"):
            if self.server.seeded_history in ("mixed", "paged"):
                return self.json_reply(dict(messages=mixed_history(self.server.seeded_history == "paged")))
            if self.server.seeded_history == "articles":
                return self.json_reply(dict(messages=article_history()))
            if self.server.seeded_history == "hours":
                rows = []
                for i in range(2):
                    card = hour_card(i)
                    rows.append(dict(id=f"hq{i}", role="user", content="这个时辰如何？", citations=[],
                                     created_at=card["observed_at"], shape_context=card))
                    rows.append(dict(id=f"ha{i}", role="assistant", content=card["pillar"] + "时的解读。",
                                     detail=card["pillar"] + "时的完整推演。", citations=[],
                                     created_at=card["observed_at"], answer_mode="tianji"))
                return self.json_reply(dict(messages=rows))
            if self.server.seeded_history == "star":
                rows = []
                topics = [
                    ("今年桃花如何？", "先从愿意再见一面的人聊起。"),
                    ("下个月财运怎么样？", "先看回款，再谈新的投入。"),
                    ("今天几点出门合适？", "避开最忙的时段，给路上多留些时间。"),
                    ("今天总觉得有点心浮气躁，静不下来。", "先把手里的事收个尾。今天丁火浮在表层，甲木遇旺火时，容易一下子惦记很多事。先放下两件不紧急的事，出去走一走，再看还有什么值得挂心。"),
                ]
                detail = (
                    "先把今天最重要的一件事写下来。问问自己，这件事做到哪一步，今晚就能安心休息？\n\n"
                    "丁火像灯，宜有一处落脚。手边开着许多事，心念来回跳，很容易把“还没开始”也算成“没做完”。\n\n"
                    "把事情分成两行。一行写今天答应别人的事，另一行留给想做、却还没有约定时间的事。先看第一行。\n\n"
                    "若眼下等的是一条回复，就给对方留出时间。把下一次查看消息的时间写在纸上，在那之前，安心去做别的。\n\n"
                    "若是拿不准该选哪条路，先想一个明天就能试的小动作。试过之后再决定，常比在心里来回推演轻松。\n\n"
                    "等到手头的事收了尾，出去散一会儿步。回来后再看刚才写下的两行字，挑出明天想先做的那件事。\n\n"
                    "今晚可以收在这里了。"
                )
                for i, (question, answer) in enumerate(topics):
                    stamp = f"2026-12-20T17:0{i}:00Z"
                    rows.append(dict(id=f"sq{i}", role="user", created_at=stamp, content=question, citations=[]))
                    rows.append(dict(id=f"sa{i}", role="assistant", created_at=stamp, content=answer, answer_mode="tianji",
                                     detail=detail if i == 3 else answer + "\n\n" + "\n\n".join(FOLLOWUP_SECTIONS),
                                     citations=[dict(book="道德经", chapter="第二十六章", quote="重为轻根，静为躁君。")]))
                return self.json_reply(dict(messages=rows))
            rows = [dict(id=f"old-{i}", role="user" if i % 2 else "assistant", content=f"历史第{i}条",
                         citations=[], created_at="") for i in range(1, 45)]
            if self.server.seeded_history == "readings":
                for reply in rows[1::2]:
                    reply["answer_mode"] = "tianji"
            self.json_reply(dict(messages=rows))
        elif self.path.endswith("/analytics/consent"):
            build = self.headers.get("X-Guigui-Build", "")
            if build.isdigit() and int(build) >= 15:
                self.server.usage_default = True
            choice = getattr(self.server, "usage_choice", None)
            self.json_reply(dict(enabled=choice if choice is not None else getattr(self.server, "usage_default", False)))
        elif self.path.endswith("/me"):
            self.json_reply(dict(username="streamQA", phone="+8613900000001", role="user", expires_at="2050-01-01T00:00:00Z"))
        else:
            self.json_reply(dict(conversations=[]))

    def do_PUT(self):
        if self.path.endswith("/analytics/consent"):
            data = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))))
            self.server.usage_choice = data["enabled"]
            return self.json_reply(dict(enabled=self.server.usage_choice))
        if self.path.endswith("/profile") and getattr(self.server, "pair_posts", None) is not None:
            self.server.pair_posts.append(("profile",))
        if self.server.birth_mode not in ("address", "editable", "legacy") or not self.path.endswith("/profile"):
            return self.json_reply({"error": {"code": "unavailable", "message": "测试档案只读"}}, 405)
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))))
        self.server.saved_birth = body["profile"]
        self.json_reply(dict(profile=self.server.saved_birth, profile_revision="edited", guide_completed=True))

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))) or "{}")
        if self.path.endswith("/reset"):
            for gate in self.server.thinking_gates.values():
                gate.set()
            self.server.thinking_gates = {name: Event() for name in ("reading", "text", "done", "stopped")}
            self.server.reading = False
            self.server.resume_mode = None
            self.server.active_cancel = None
            self.server.turn_ids.clear()
            self.server.counts.clear()
            self.server.desk_requests = []
            for gate in self.server.followup_gates:
                gate.set()
            self.server.followup_gates = [Event() for _ in FOLLOWUPS]
            self.server.followup_large = False
            self.server.seeded_history = False
            self.server.photos.clear()
            self.server.photo_history.clear()
            self.server.usage_default = False
            self.server.usage_choice = None
            self.server.character_events = {}
            self.server.chat_count = 0
            self.server.pair_posts = None
            self.server.suggestions.clear()
            self.server.daily_brief = None
            self.server.birth_mode = None
            self.server.saved_birth = None
            self.server.impressions = None
            self.json_reply(dict(ok=True))
        elif self.path == "/pair/watch":
            self.server.pair_posts = []
            self.json_reply(dict(ok=True))
        elif self.path in ("/pair/local", "/pair/retried", "/pair/continued"):
            posts = self.server.pair_posts
            if self.path == "/pair/local":
                ok = posts == [] and self.server.chat_count == 0
            else:
                continued = self.path == "/pair/continued"
                ok = (self.server.chat_count == 1 and len(posts) == (3 if continued else 2)
                      and posts[0] == posts[1] and posts[0][0].endswith("/conversations/fixture-1/messages"))
                if ok and continued:
                    ok = (posts[2][0] == posts[0][0]
                          and posts[2][1]["client_id"] != posts[0][1]["client_id"])
            self.json_reply(dict(ok=ok), 200 if ok else 409)
        elif self.path == "/impression-test/enable":
            self.server.impressions = ImpressionFixture()
            self.json_reply(dict(ok=True))
        elif self.server.impressions and self.path == "/impression-test/tomorrow":
            self.server.impressions.day += timedelta(days=1)
            self.server.impressions.start_day()
            self.json_reply(dict(ok=True))
        elif self.server.impressions and self.path == "/impression-test/fail-answer":
            self.server.impressions.fail_answer = True
            self.json_reply(dict(ok=True))
        elif self.server.impressions and self.path == "/impression-test/unavailable":
            self.server.impressions.unavailable = True
            self.json_reply(dict(ok=True))
        elif self.server.impressions and self.path == "/impression-test/answers":
            stored = {key: row["answer"] for key, row in self.server.impressions.answers.items()}
            self.json_reply(dict(ok=stored == body), 200 if stored == body else 409)
        elif self.server.impressions and self.path == "/guigui/api/v1/impressions":
            return self.impressions(body)
        elif self.path in ("/birth/known", "/birth/unknown", "/birth/empty", "/birth/editable",
                           "/birth/hidden-wood", "/birth/no-wood", "/birth/address", "/birth/legacy"):
            self.server.birth_mode = self.path.split("/")[-1]
            self.json_reply(dict(ok=True))
        elif self.path == "/birth/check-address":
            profile = self.server.saved_birth or {}
            ok = (profile.get("birth_country") == "CN" and profile.get("birth_district") == "海淀区"
                  and profile.get("birthplace") == "中国 北京市 海淀区" and profile.get("birth_address") == "颐和园路5号"
                  and profile.get("birth_timezone") == "Asia/Shanghai" and 116.25 < (profile.get("birth_longitude") or 0) < 116.37
                  and len(profile.get("pillars", {})) == 4)
            self.json_reply(dict(ok=ok), 200 if ok else 409)
        elif self.path == "/birth/check-edited-hour":
            profile = self.server.saved_birth or {}
            ok = profile.get("hour_known") is False and profile.get("hour") is None and profile.get("minute") is None
            self.json_reply(dict(ok=ok), 200 if ok else 409)
        elif self.path.startswith("/followup/release/"):
            n = int(self.path.rsplit("/", 1)[1])
            self.server.followup_gates[n - 1].set()
            self.json_reply(dict(ok=True))
        elif self.path == "/companion/start":
            self.server.usage_choice = True
            self.json_reply(dict(ok=True))
        elif self.path.endswith("/analytics/events"):
            for item in body.get("events", []):
                code = item["code"]
                if code.startswith("character."):
                    counts = self.server.character_events
                    counts[code] = counts.get(code, 0) + item["count"]
            self.json_reply(dict(ok=True))
        elif self.path in ("/companion/check", "/companion/tap"):
            expected = {"character.tap": 1}
            if self.path == "/companion/check":
                expected.update({"character.expand": 2, "character.collapse": 2})
            deadline = time.monotonic() + 4
            while self.server.character_events != expected and time.monotonic() < deadline:
                time.sleep(0.05)
            ok = self.server.character_events == expected
            self.json_reply(dict(ok=ok, counts=self.server.character_events), 200 if ok else 409)
        elif self.path == "/history/seed":
            self.server.seeded_history = True
            self.json_reply(dict(ok=True))
        elif self.path in ("/history/star", "/history/readings", "/history/hours", "/history/mixed", "/history/paged", "/history/articles"):
            self.server.seeded_history = self.path.split("/")[-1]
            self.json_reply(dict(ok=True))
        elif self.path == "/reading":
            # Opt in only for professional variants of the synthetic transport cases.
            self.server.reading = True
            self.json_reply(dict(ok=True))
        elif self.path == "/followup/large":
            self.server.followup_large = True
            self.json_reply(dict(ok=True))
        elif self.path == "/followup/check":
            ok = self.server.chat_count == 1 and self.server.counts == {question: 1 for question in FOLLOWUPS}
            self.json_reply(dict(ok=ok), 200 if ok else 409)
        elif self.path == "/daily/check":
            ok = self.server.daily_brief and body.get("brief") == self.server.daily_brief
            self.json_reply(dict(ok=ok), 200 if ok else 409)
        elif self.path == "/suggestions/check":
            turns = self.server.suggestions
            ok = ([content for content, _ in turns] == list(SUGGESTIONS)
                  and turns[0][1] != turns[1][1]
                  and all(self.server.counts.get(q) == 1 for q in SUGGESTIONS))
            self.json_reply(dict(ok=ok), 200 if ok else 409)
        elif self.path == "/birth/check-single-turn":
            ok = self.server.counts == {"chart visit": 1}
            self.json_reply(dict(ok=ok), 200 if ok else 409)
        elif self.path in ("/resume/ripple", "/resume/stop", "/resume/manual"):
            self.server.resume_mode = self.path.split("/")[-1]
            self.server.disconnect = Event()
            self.server.busy = Event()
            self.server.resume_posts = []
            self.server.cancels = []
            self.json_reply(dict(ok=True))
        elif self.path == "/resume/drop":
            self.server.disconnect.set()
            self.json_reply(dict(ok=True))
        elif self.path == "/resume/wait":
            self.json_reply(dict(ok=True), 200 if self.server.busy.wait(4) else 409)
        elif self.path == "/resume/check":
            posts = self.server.resume_posts
            path, key, _, shape, _, _ = posts[0]
            ok = (self.server.chat_count == 1 and all(post == posts[0] for post in posts)
                  and posts[0][-1] == "Bearer test-only")
            if self.server.resume_mode in ("ripple", "manual"):
                expected = 2 if self.server.resume_mode == "manual" else 3
                ok = (ok and key and len(posts) == expected and not self.server.cancels and shape
                      and shape.get("layer") == "ripple" and shape.get("mode") == "explicit")
            else:
                ok = ok and len(posts) >= 2 and self.server.cancels == [
                    (f"{path}/{key}/cancel", "Bearer test-only", {}, len(posts))]
            self.json_reply(dict(ok=bool(ok)), 200 if ok else 409)
        elif self.path.endswith("/cancel"):
            if self.server.resume_mode:
                self.server.cancels.append((self.path, self.headers.get("Authorization"), body, len(self.server.resume_posts)))
            cancelled = self.server.active_cancel == self.path
            if cancelled:
                self.server.active_cancel = None
            self.json_reply(dict(ok=True, cancelled=cancelled))
        elif self.path == "/desk/verify":
            expected = [DESK_HELLO, body["brief"], DESK_NEXT, DESK_DAILY]
            same_thread = [("/guigui/api/v1/conversations/fixture-1/messages", q) for q in expected]
            ok = self.server.desk_requests == same_thread and self.server.chat_count == 1
            self.json_reply(dict(ok=ok), 200 if ok else 409)
        elif self.path.startswith("/thinking/") and self.path[10:] in self.server.thinking_gates:
            self.server.thinking_gates[self.path[10:]].set()
            self.json_reply(dict(ok=True))
        elif self.path.endswith("/login"):
            if (body.get("phone"), body.get("username"), body.get("password")) != ("13900000001", "streamQA", "StreamFixture720!"):
                return self.json_reply({"error": {"code": "invalid_login", "message": "测试账号凭据有误"}}, 401)
            self.json_reply(dict(username="streamQA", token="test-only", phone="+8613900000001", role="user", expires_at="2050-01-01T00:00:00Z"))
        elif self.path.endswith("/conversations"):
            self.server.chat_count += 1
            self.json_reply(dict(conversation=dict(id=f"fixture-{self.server.chat_count}", title="对话",
                                                   updated_at="", created_at="")))
        elif self.path.endswith("/analysis"):
            self.json_reply(dict(status="unavailable", citations=[]))
        elif self.path.endswith("/messages"):
            if getattr(self.server, "pair_posts", None) is not None:
                self.server.pair_posts.append((self.path, body))
                text = body.get("content", "")
                # Swapped seats: only the anonymous pillars, owner side and question may leave the device.
                question = PAIR_NEXT if len(self.server.pair_posts) == 3 else PAIR_QUESTION
                expected = ["合盘（不用账号档案，乙方是我）", "甲方：丙子 壬辰 戊子 壬子", "乙方：庚辰 戊子 甲寅 己巳", question]
                if set(body) != {"content", "client_id"} or not body["client_id"] or text.splitlines() != expected:
                    return self.json_reply(dict(error=dict(code="context", message="合盘上下文不符合预期")), 400)
                if len(self.server.pair_posts) == 1:
                    return self.json_reply(dict(error=dict(code="busy", message="请稍后重试")), 503)
            self.answer(body)
        else:
            self.json_reply(dict(ok=True))

    def answer(self, body):
        content, key = body["content"], body["client_id"]
        if "text/event-stream" not in self.headers.get("Accept", ""):
            return self.json_reply({}, 406)
        if self.server.resume_mode:
            if body.get("continue_in_background") is not True:
                return self.json_reply({}, 400)
            self.server.resume_posts.append((self.path, key, content, body.get("shape_context"),
                                             body.get("image_jpeg", body.get("image_jpegs")), self.headers.get("Authorization")))
            if ((self.server.resume_mode == "stop" and len(self.server.resume_posts) > 1)
                    or (self.server.resume_mode == "ripple" and len(self.server.resume_posts) == 2)):
                self.server.busy.set()
                return self.json_reply({"error": {"code": "conversation_busy", "message": "仍在回答"}}, 409)
        # Identical follow-ups can belong to different turns. Only retries reuse the ID.
        replay = key in self.server.turn_ids
        fingerprint = (content, body.get("image_jpeg"), body.get("image_jpegs"))
        if replay and self.server.turn_ids[key] != fingerprint:
            return self.json_reply({"error": {"code": "wrong_id", "message": "不同问题复用了消息 ID"}}, 409)
        if content in ("cancel", "cancel in chat", "broken", "failed", "interrupt", RETRY_DESK) and content in self.server.counts and not replay:
            return self.json_reply({"error": {"code": "wrong_id", "message": "重试更换了消息 ID"}}, 409)
        self.server.turn_ids[key] = fingerprint
        if self.server.birth_mode in ("empty", "unknown") and (
                set(body).intersection(("analysis_input", "observation_context", "daily_fortune"))
                or body.get("shape_context") is not None):
            return self.json_reply({"error":{"code":"stale", "message":"资料不全仍带入分析"}}, 409)
        if content in ("interrupt", "next") and "analysis_input" in body:
            return self.json_reply({"error": {"code": "stale", "message": "携带了不适用的排盘"}}, 409)
        if content == "fresh chat" and (not self.path.endswith("/conversations/fixture-1/messages")
                                        or self.server.chat_count != 1 or replay
                                        or any(body.get(k) for k in ("shape_context", "image_jpeg", "image_jpegs"))):
            return self.json_reply({"error": {"code": "wrong_thread", "message": "新对话沿用旧会话或附件"}}, 409)
        if content == "next" and "profile_revision" in body:
            return self.json_reply({"error": {"code": "stale", "message": "档案读取失败后携带了旧版本"}}, 409)
        count = self.server.counts.get(content, 0) + 1
        self.server.counts[content] = count
        user = dict(id="u-" + key, role="user", content=content, citations=[], created_at="")
        if "image_jpegs" in body:
            photos = body["image_jpegs"]
            if "image_jpeg" in body or not isinstance(photos, list) or not 2 <= len(photos) <= 4:
                return self.json_reply({}, 400)
        else:
            photos = [body["image_jpeg"]] if "image_jpeg" in body else []
        if photos:
            try:
                images = [base64.b64decode(photo, validate=True) for photo in photos]
            except (ValueError, TypeError):
                return self.json_reply({}, 400)
            if any(len(img) > 2 * 1024 * 1024 or not img.startswith(b"\xff\xd8") for img in images):
                return self.json_reply({}, 400)
            ids = [f"star-{key}-{index}" for index in range(len(images))]
            self.server.photos.update(zip(ids, images))
            user.update(image_id=ids[0], image_ids=ids)
        if "shape_context" in body:
            user["shape_context"] = body["shape_context"]
        assistant = dict(id="a-" + key, role="assistant", content="收到完整回答：" + content,
                         citations=[dict(book="测试典籍", chapter="测试章节")], created_at="")
        if content == "single sentence":
            assistant.update(content="先把想做的事和已经答应的事分开写下来，看看眼下还能留多少时间给自己，等心里有数了再决定。", citations=[])
        if content == "short sentence":
            assistant.update(content="先想想你最想保留的。", citations=[])
        if content == "接下来一个月我的财运怎么样":
            assistant.update(content="这一个月先看回款。谈好多少钱只是第一步，付款日期和验收条件也要一起定下来。",
                             detail="你问的是接下来一个月。先分开看谈成的机会和实际到账的时间。\n\n盘里财星透出，可以把它当成一个提醒，先把报价谈清楚。遇到要分期的合作，尤其要留意每一笔钱什么时候能收回来。",
                             citations=[])
        if content == "layout":
            assistant.update(content="你家过道窄，屏风先别买。站在门外看看，开门时要是能一眼看到屋里，可以先试试半透帘，既挡视线也不挤占通道。",
                             detail="先看门内外的通路。\n\n" + "门边留出通道。\n\n" * 36 + "最后再看采光。",
                             citations=[dict(book="阳宅指南", chapter="第五开门引路诀", source_kind="classic",
                                             quote="既辨门时更辨路，内路外路须兼顾"),
                                        dict(book="癸癸风水规则", chapter="入口与通行", source_kind="rule")])
        if self.server.seeded_history == "hours" and content == "这个时辰宜做什么？":
            card = body.get("shape_context", hour_card(1))
            if card not in (hour_card(0), hour_card(1)):
                return self.json_reply({"error": {"code": "wrong_hour", "message": "时辰没有跟随原轮"}}, 409)
            assistant.update(content="追问的是" + card["pillar"] + "时。", citations=[], answer_mode="tianji")
        if content in (DESK_HELLO, DESK_SHORT, DESK_LONG, DESK_NEXT, DESK_DAILY):
            self.server.desk_requests.append((self.path, content))
        if content in MODE_REPLIES:
            mode, text = MODE_REPLIES[content]
            assistant.update(content=text, answer_mode=mode, citations=[])
            if content in MODE_DETAILS:
                assistant["detail"] = MODE_DETAILS[content]
        impressions = self.server.impressions
        if impressions and content in IMPRESSION_CHAT:
            assistant.update(content=IMPRESSION_CHAT[content], answer_mode="renli", citations=[])
        if photos and not self.server.resume_mode:
            conversation = self.path.split("/")[-2]
            assistant["client_id"] = key
            self.server.photo_history.setdefault(conversation, {})[key] = (user, assistant)
        # Explicit classifications (including legacy/unknown modes) always win.
        reading = self.server.reading and "answer_mode" not in assistant
        mode_field = {"answer_mode": "tianji"} if reading else {}
        assistant.update(mode_field)
        reply = dict(user_message=user, message=assistant)
        if content in ("那下个月呢？", "试试旧版"):
            return self.json_reply(reply)
        if self.server.resume_mode and len(self.server.resume_posts) > 1:
            return self.json_reply(reply)
        if (replay and "shape_context" not in body and content != RETRY_DESK) or content in ("next", "chart visit"):
            return self.json_reply(reply)  # Legacy content negotiation + same-ID replay.
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()

        def event(name, value):
            raw = ("event: " + name + "\r\ndata: " + json.dumps(value, ensure_ascii=False) + "\r\n\r\n").encode()
            # Split a Chinese scalar's UTF-8 encoding across actual transport writes.
            first = next((i + 1 for i, byte in enumerate(raw) if byte >= 128), 1)
            self.wfile.write(raw[:first]); self.wfile.flush()
            time.sleep(.02)
            self.wfile.write(raw[first:]); self.wfile.flush()

        try:
            self.wfile.write(b": heartbeat\r\n\r\n")
            if self.server.resume_mode == "stop" or content in ("cancel", "cancel in chat", "stopthinking", RETRY_DESK):
                self.server.active_cancel = f"{self.path}/{key}/cancel"
            event("start", {"client_id": key})
            if getattr(self.server, "pair_posts", None) is not None:
                answer = PAIR_LONG_ANSWER if content.endswith(PAIR_NEXT) else PAIR_ANSWER
                assistant.update(content=answer, citations=[], answer_mode="renli")
                event("delta", {"text": answer, "answer_mode": "renli"})
                event("done", reply)
                return
            if self.server.resume_mode:
                if self.server.resume_mode in ("stop", "manual"):
                    event("delta", {"text": "已收到的前半段", "answer_mode": "tianji" if reading else "renli"})
                else:
                    event("progress", {"phase": "chart"})
                self.server.disconnect.wait(60)
                return
            if content in MODE_REPLIES:
                if content == RETRY_DESK:
                    if replay:
                        event("done", reply)  # A successful replay has no delta.
                    else:
                        event("delta", {"text": text, "answer_mode": mode})
                        self.server.thinking_gates["done"].wait(60)  # EOF or an explicit stop while reading.
                    return
                if content == EARLY_CHART:
                    event("progress", {"phase": "chart", "answer_mode": mode})
                    if not self.server.thinking_gates["text"].wait(60):
                        return
                if content == "这间房的风水怎么样？":
                    event("progress", {"phase": "understanding"})
                    if not self.server.thinking_gates["text"].wait(40):
                        return
                if content in ("我想歇一会儿。", DONE_ONLY):
                    event("done", reply)
                    return
                if content == "最近财运怎么样？":
                    event("progress", {"phase": "chart", "answer_mode": mode})
                if content in ("这间房的风水怎么样？", EARLY_CHART, LONG_LAYOUT, WINDOW_DESK):
                    # The same gate holds an unfinished first phrase or a long unsplit legacy answer.
                    first = text if content in (LONG_LAYOUT, WINDOW_DESK) else text[:4]
                    event("delta", {"text": first, "answer_mode": mode})
                    if not self.server.thinking_gates["done"].wait(60):
                        return
                    if first != text:
                        event("delta", {"text": text[len(first):]})
                else:
                    event("delta", {"text": text[:4], "answer_mode": mode})
                    event("delta", {"text": text[4:]})
                event("done", reply)
                return
            gated = content in (*FOLLOWUPS, "growing", "cancel", "history followup")
            if "detail" in assistant or ("answer_mode" in assistant and not (reading and gated)):
                event("delta", {"text": assistant["content"], **mode_field})
                if impressions and content in IMPRESSION_CHAT:
                    impressions.completed(self.path.split("/")[-2], user, assistant)
                event("done", reply)
                return
            if content == "growing":
                # Hold the rest while the reader scrolls away from the first paragraph.
                parts = [f"{n+1}. " + FOLLOWUP_SECTIONS[n % len(FOLLOWUP_SECTIONS)] for n in range(60)]
                gates = self.server.thinking_gates
                event("delta", {"text": "\n\n".join(parts[:16]), **mode_field})
                if gates["text"].wait(60):
                    event("delta", {"text": "\n\n" + "\n\n".join(parts[16:])})
                    if gates["done"].wait(60):
                        assistant.update(content="\n\n".join(parts), citations=[])
                        event("done", reply)
                return
            if (photos or content in ("今晚如何静心？", "哪些事可以先缓缓？", "这个时辰要注意什么？",
                                     "这个时辰适合做什么？", "这周有什么要留意的？",
                                     "月令为什么会影响日主强弱？", "下班后怎么让自己松口气？")
                    or content in ("single sentence", "short sentence")
                    or content.startswith(("今天为什么宜", "我的日主是甲木"))):
                event("delta", {"text": assistant["content"]})
                event("done", reply)
                return
            if content == "ripple followup":
                assistant.update(content="重复引用时辰" if "shape_context" in body else "本轮没有重复引用", citations=[])
                event("delta", {"text": assistant["content"]})
                event("done", reply)
                return
            if "shape_context" in body:
                event("delta", {"text": assistant["content"]})
                event("done", reply)
                return
            if content in FOLLOWUPS:
                ordinal = FOLLOWUPS.index(content)
                self.trace_followup("request", ordinal)
                event("progress", {"phase": "composing"})
                time.sleep(0.55)
                paragraphs = ([f"第{ordinal+1}轮正文。"] +
                              [f"{n+1}. " + FOLLOWUP_SECTIONS[(ordinal+n) % len(FOLLOWUP_SECTIONS)]
                               for n in range(78 if self.server.followup_large and ordinal == 0 else 16)])
                answer = "\n\n".join(paragraphs)
                assistant.update(content=answer, citations=[])
                width = 75 if self.server.followup_large and ordinal == 0 else 34
                for offset in range(0, len(answer), width):
                    chunk = {"text": answer[offset:offset+width]}
                    if offset == 0:
                        chunk["answer_mode"] = "tianji" if reading else "renli"
                    event("delta", chunk)
                    if offset == 0:
                        self.trace_followup("first_delta", ordinal)
                    time.sleep(0.045)
                if self.server.followup_gates[ordinal].wait(40):
                    event("done", reply)
                    self.trace_followup("done", ordinal)
                return
            if content == "history followup":
                if not self.path.endswith("/conversations/older/messages"):
                    return
                event("delta", {"text": assistant["content"], **mode_field})
                event("done", reply)
                return
            if content in SUGGESTIONS:
                if self.server.birth_mode == "known" and body.get("profile_revision") == "fixture":
                    card = body.get("daily_fortune")
                    if card and card["timezone"] == body["observation_context"]["timezone"]:
                        self.server.daily_brief = (f"今日运势，{card['score']}分。宜，{'、'.join(card['suitable'])}。"
                                                   f"不宜，{'、'.join(card['avoid'])}。")
                self.server.suggestions.append((content, self.path))
                event("delta", {"text": assistant["content"]})
                event("done", reply)
                return
            if content in ("winter walk", "子月的戊土怎么调候？"):
                gates = self.server.thinking_gates
                event("progress", {"phase": "understanding"})
                event("delta", {"text": " \n"})
                if not gates["reading"].wait(90):
                    return
                sources = [dict(book="穷通宝鉴", chapter="三冬戊土"), dict(book="滴天髓", chapter="寒暖")]
                event("progress", {"phase": "reading", "sources": sources})
                if not gates["text"].wait(90):
                    return
                if content.startswith("子月"):
                    first, last, mode = "子月看戊土，先辨寒暖。", "还要结合原局看火有无根气。", "tianji"
                else:
                    first, last, mode = "冬夜散步，先找一条有路灯的小路。", "走到街角就可以折返。", "renli"
                assistant.update(content=first + last, citations=[sources[0]], answer_mode=mode)
                event("delta", {"text": first, "answer_mode": mode})
                # A stale status must never re-expand the character over visible text.
                event("progress", {"phase": "composing"})
                if gates["done"].wait(90):
                    event("delta", {"text": last})
                    event("done", reply)
                return
            if content == "stopthinking":
                # A slow older server may never supply a progress event.
                if self.server.thinking_gates["stopped"].wait(90):
                    self.server.active_cancel = None
                    event("done", reply)
                return
            opening = {"text": "第一段到了🌧️"}
            if content == "cancel":
                opening.update(mode_field)
            if content in ("scroll", "cancel in chat"):
                opening["answer_mode"] = "renli"
            event("delta", opening)
            if content in ("broken", "interrupt"):
                return  # EOF without a done event.
            if content == "failed":
                event("error", {"status": 503, "error": {"code": "busy", "message": "测试服务暂忙"}})
                return
            if content in ("cancel", "cancel in chat"):
                time.sleep(12)
                if self.server.active_cancel == f"{self.path}/{key}/cancel":
                    self.server.active_cancel = None
                event("done", reply)
                return
            time.sleep(3)
            event("delta", {"text": "\n" + "\n".join(f"这是第{i}行，用于验证长回答的滚动。" for i in range(1, 36))})
            time.sleep(6)
            event("delta", {"text": "\n后续还在继续。"})
            time.sleep(4)
            event("done", reply)
        except (BrokenPipeError, ConnectionResetError):
            pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=19737)
    parser.add_argument("--followup-log")
    args = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), ChatFixture)
    server.followup_log = args.followup_log
    server.followup_gates = []
    server.seeded_history = False
    server.reading = False
    server.resume_mode = None
    server.active_cancel = None
    server.turn_ids, server.counts = {}, {}
    server.photos, server.photo_history = {}, {}
    server.chat_count = 0
    server.suggestions = []
    server.thinking_gates = {}
    server.birth_mode = None
    server.saved_birth = None
    server.impressions = None
    server.serve_forever()
