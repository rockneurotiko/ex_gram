#!/usr/bin/env python3
"""Inline mode: article and photo results, answer options, chosen_inline_result.

Usage: python3 lab/examples/inline.py [--lib master|default|<path>]
Needs inline mode and inline feedback (100%) enabled for the test bot in BotFather.
"""
from harness import BOT, Scenario

s = Scenario("inline")
s.start_bot("inline_bot.ex", "InlineBot", secs=200, allowed=["message", "inline_query", "chosen_inline_result", "callback_query"])
chat = BOT  # the private chat with the bot; inline results are sent there


def inline(query, click=None):
    a = ["inline", "--bot", BOT, "--query", query, "--chat", chat]
    if click is not None:
        a += ["--click", str(click)]
    return s.tg(*a)


def answer(pred):
    """The newest answerInlineQuery whose args match, awaited: the results can reach the CLI
    before the bot's request reaches the evidence file, and older answers stay in it."""
    return s.until(lambda: next((r for r in reversed(s.requests("answerInlineQuery"))
                                 if pred(r.get("args") or {})), None))


try:
    r = inline("articles")
    rows = r["data"]["results"] if r["ok"] else []
    s.check("articles: two article results reach the user", [x["type"] for x in rows] == ["article", "article"], r)
    s.check("articles: titles and descriptions", [x["title"] for x in rows] == ["First", "Second"]
            and rows[0]["description"] == "desc a1", rows)
    s.check("bot received the inline_query update", any(u["inline_query"]["query"] == "articles" for u in s.updates("inline_query")))
    ans = answer(lambda a: "cache_time" in a)
    s.check("answerInlineQuery ok with cache_time and is_personal",
            ans and ans["ok"] and ans["args"].get("cache_time") == 0 and ans["args"].get("is_personal") is True, ans)

    r = inline("articles", click=0)
    sent = r["data"].get("sent") if r["ok"] else None
    s.check("click sends the article text into the chat", sent and sent["text"] == "text one", r)
    chosen = s.until(lambda: s.updates("chosen_inline_result"))
    if chosen:
        c = chosen[-1]["chosen_inline_result"]
        s.check("chosen_inline_result update has result id and query", c["result_id"] == "a1" and c["query"] == "articles", c)
    else:
        s.skip("chosen_inline_result update", "never delivered: set Inline feedback to 100% for the bot in BotFather (/setinlinefeedback)")

    r = inline("html", click=0)
    sent = r["data"].get("sent") if r["ok"] else None
    s.check("html content: text delivered, formatted by parse_mode", sent and sent["text"] == "bold and it", r)

    r = inline("photos")
    rows = r["data"]["results"] if r["ok"] else []
    s.check("photos: one photo result", [x["type"] for x in rows] == ["photo"], r)
    r = inline("photos", click=0)
    sent = r["data"].get("sent") if r["ok"] else None
    s.check("click on photo result sends a photo with caption", sent and sent["media"] == "MessageMediaPhoto"
            and sent["text"] == "photo caption", r)

    r = inline("mixed")
    rows = r["data"]["results"] if r["ok"] else []
    s.check("mixed: article and photo in one answer", [x["type"] for x in rows] == ["article", "photo"], r)

    r = inline("buttons", click=0)
    sent = r["data"].get("sent") if r["ok"] else None
    s.check("result with reply_markup keeps its button", sent and sent["buttons"] == [["Press"]], r)
    if sent:
        msgs = s.latest(chat, 3)
        mid = next((m["id"] for m in msgs if m["buttons"]), None)
        c = s.tg("click", "--chat", chat, "--msg", str(mid), "--text", "Press") if mid else {"ok": False}
        s.check("callback from an inline-sent message: bot answers with inline_message_id",
                c["ok"] and c["data"]["answer_text"] == "inline press", c)
        # The click returns once the message on Telegram changed, which can be a moment before
        # the bot's editMessageText request reaches the evidence file, so the request is awaited.
        ed = s.until(lambda: s.requests("editMessageText"))
        s.check("edit(:inline) on that callback is accepted by Telegram", ed and ed[-1]["ok"], ed[-1:])

    r = inline("empty")
    last = answer(lambda a: isinstance(a.get("button"), dict))
    s.check("empty results: no results, answer with a button is accepted",
            r["ok"] and r["data"]["results"] == [] and last and last["ok"], r)
    args = last["args"] if last else {}
    s.check("answer button is sent as a JSON object", isinstance(args.get("button"), dict)
            and args["button"].get("start_parameter") == "from_inline", args)

    r = inline("paged")
    last = answer(lambda a: "next_offset" in a)
    s.check("paged: next_offset accepted", r["ok"] and last and last["ok"]
            and last["args"].get("next_offset") == "2", r)

    r = inline("dsl", click=0)
    sent = r["data"].get("sent") if r["ok"] else None
    s.check("DSL answer_inline_query(cnt, results, opts) answers", sent and sent["text"] == "dsl text", r)
finally:
    s.finish()
