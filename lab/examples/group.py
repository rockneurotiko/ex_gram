#!/usr/bin/env python3
"""Supergroup behaviour of a bot: privacy mode, commands, replies, mentions, admin methods.

Usage: python3 lab/examples/group.py [--lib master|default|<path>]
Needs TEST_GROUP_ID in .env, the test bot as administrator, privacy mode on (BotFather default).
The bot is demoted to member for the privacy half and promoted back (rights below) at the end.
"""
import time

from harness import BOT, BOT_ID, OTHER_BOT, Scenario, env_id

G = env_id("TEST_GROUP_ID")
RIGHTS = "change_info,delete_messages,invite_users,pin_messages,ban_users,manage_call"

s = Scenario("group")
s.start_bot("group_bot.ex", "GroupBot", secs=800,
            allowed=["message", "edited_message", "callback_query", "my_chat_member", "chat_member"])


def texts():
    return [u["message"].get("text") for u in s.updates("message") if u["message"]["chat"]["id"] == G]


def notes():
    return [e["text"] for e in s.events("note")]


def ask(text, timeout=12, **kw):
    """Send as the owner, return the first incoming message that follows."""
    mid = s.send(G, text, **kw)
    if not mid:
        return None, None  # a failed send must not let an older reply satisfy the check
    msgs = s.wait(G, mid, timeout=timeout)
    return mid, (msgs[0] if msgs else None)


def find(text, prefix, wait=8):
    """Send, then look in the recent history for the bot's message starting with prefix."""
    mid = s.send(G, text)
    if not mid:
        return None
    time.sleep(wait)
    return next((x for x in s.latest(G, 8) if x["id"] > mid and (x["text"] or "").startswith(prefix)), None)


def role(r):
    return r["data"]["dialogs"][0]["bot_participant"] if r["ok"] and r["data"]["dialogs"] else None


try:
    # ---- phase A: the bot is a plain member, privacy mode applies ----
    r = s.tg("promote", "--chat", str(G), "--user", BOT, "--rights", "none")
    s.check("setup: bot demoted to member", r["ok"], r)
    mc = s.until(lambda: [n for n in notes() if n.startswith("my_chat_member")])
    s.check("my_chat_member update on demotion (administrator -> member)",
            mc and "administrator -> member" in mc[-1], mc)

    mid, m = ask("/ping")
    s.check("member: /ping answered", m and m["text"] == "pong" and m["sender_id"] == BOT_ID, m)
    pong_id = m["id"] if m else None
    mid, m = ask("/ping" + BOT)
    s.check("member: /ping@botname answered", m and m["text"] == "pong", m)

    before = len(texts())
    mid, m = ask("/ping" + OTHER_BOT, timeout=6)
    s.check("member: command addressed to another bot is not answered", m is None, m)
    s.check("member: command for another bot never reaches the bot",
            "/ping" + OTHER_BOT not in texts(), texts()[before:])

    mid, m = ask("plain text under privacy", timeout=6)
    s.check("member: plain text gets no answer", m is None, m)
    s.check("member: plain text is not delivered by Telegram", "plain text under privacy" not in texts())

    mid, m = ask("reply to the bot", reply_to=pong_id)
    s.check("member: reply to a bot message is delivered and answered",
            m and m["text"] == "text: reply to the bot", m)

    mid, m = ask(BOT + " mention lab", timeout=6)
    s.check("member: a plain @mention is not delivered under privacy mode",
            m is None and not any("mention lab" in (t or "") for t in texts()), m)

    mid, m = ask("/info")
    s.check("member: /info shows status member, type supergroup, title",
            m and "type=supergroup" in m["text"] and "status=member" in m["text"], m and m["text"])

    mid, m = ask("/buttons")
    s.check("member: /buttons sends inline keyboard", m and m["buttons"] == [["Go"]], m)
    if m and m["buttons"]:
        c = s.tg("click", "--chat", str(G), "--msg", str(m["id"]), "--text", "Go")
        s.check("group callback: answer text and edit", c["ok"] and c["data"]["answer_text"] == "group press"
                and c["data"]["message_after"]["text"] == "pressed in group", c)

    mid, m = ask("/pin")
    pins = s.requests("pinChatMessage")
    s.check("member: pinChatMessage is refused with a 400 error", pins and pins[-1]["ok"] is False
            and pins[-1]["result"].get("code") == 400, pins[-1:])

    # ---- phase B: administrator, sees everything ----
    r = s.tg("promote", "--chat", str(G), "--user", BOT, "--rights", RIGHTS)
    s.check("setup: bot promoted back", r["ok"], r)
    mc = s.until(lambda: [n for n in notes() if n.endswith("member -> administrator")])
    s.check("my_chat_member update on promotion (member -> administrator)", bool(mc), notes()[-3:])
    time.sleep(2)

    mid, m = ask("plain text as admin")
    s.check("admin: plain text is delivered and answered (admins bypass privacy mode)",
            m and m["text"] == "text: plain text as admin", m)

    mid, m = ask("/info")
    s.check("admin: /info shows administrator, member count, administrators",
            m and "status=administrator" in m["text"] and "count=" in m["text"], m and m["text"])
    info = [n for n in notes() if n.startswith("info chat=")]
    s.check("get_chat_member returns can_* rights for the admin bot",
            info and "can_pin_messages: true" in info[-1] and "can_delete_messages: true" in info[-1], info[-1:])

    mid, m = ask("/edit")
    s.check("bot edits its own message", s.until(lambda: any(n.startswith("edit {:ok") for n in notes())), notes()[-2:])
    time.sleep(2)
    lst = s.latest(G, 6)
    s.check("edit is visible to the user", any(x["text"] == "after" and x["edit_date"] for x in lst), [x["text"] for x in lst])

    mid, m = ask("/del")
    s.until(lambda: any(n.startswith("delete {:ok") for n in notes()))
    time.sleep(1)
    s.check("bot deletes its own message", any(n.startswith("delete {:ok, true}") for n in notes()), notes()[-2:])
    s.check("deleted message is gone for the user", all(x["text"] != "to delete" for x in s.latest(G, 8)))

    m = find("/pin", "pinned=")
    s.check("admin: pin_chat_message succeeds and get_chat shows it pinned",
            m and m["text"].startswith("pinned=true"), m and m["text"])
    s.check("pin service message reaches the bot as a pinned_message update",
            s.until(lambda: any(u["message"].get("pinned_message") for u in s.updates("message"))))
    mid, m = ask("/unpin")
    s.check("admin: unpin_chat_message clears the pin", m and m["text"] == "unpinned=true", m and m["text"])

    m = find("/title", "title ok", wait=10)
    s.check("title change service messages reach the bot (new_chat_title)",
            any(u["message"].get("new_chat_title") for u in s.updates("message")))
    s.check("set_chat_title round trip", m and "mid=ExGram Tests (lab)" in m["text"] and "back=ExGram Tests" in m["text"], m and m["text"])
    d = s.tg("dialogs", "--query", "ExGram Tests", "--limit", "5")
    titles = sorted({x["title"] for x in d["data"]["dialogs"]}) if d["ok"] else []
    s.check("title restored for the user", titles == ["ExGram Tests"], titles)

    m = find("/desc", "desc ok", wait=8)
    s.check("set_chat_description round trip and restore", m and "mid=lab description" in m["text"]
            and "restored=true" in m["text"], m and m["text"])

    mid, m = ask("/reply")
    rp = [x for x in s.requests("sendMessage") if x["args"].get("text") == "replying to you"]
    s.check("send_message with reply_parameters accepted", rp and rp[-1]["ok"], rp[-1:])
    s.check("reply message is delivered to the group", s.latest(G, 4) and any(x["text"] == "replying to you" for x in s.latest(G, 4)))

    cm = [n for n in notes() if n.startswith("chat_member")]
    s.skip("chat_member update (another user joins or leaves)",
           "needs a second account; the owner cannot be restricted or removed from their own group")
finally:
    s.tg("promote", "--chat", str(G), "--user", BOT, "--rights", RIGHTS)  # never leave the bot demoted
    s.finish()
