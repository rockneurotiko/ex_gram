#!/usr/bin/env python3
"""Channel behaviour of a bot: posting, editing, deleting, channel_post updates, forward and copy.

Usage: python3 lab/examples/channel.py [--lib master|default|<path>]
Needs TEST_CHANNEL_ID in .env and the test bot as channel administrator (post, edit, delete).
Every message created in the channel is deleted at the end.
"""
import re
import time

from harness import BOT, OWNER_ID, Scenario, env_id

C = env_id("TEST_CHANNEL_ID")
s = Scenario("channel")
s.start_bot("channel_bot.ex", "ChannelBot", secs=500,
            allowed=["message", "channel_post", "edited_channel_post"])
created = set()


def notes():
    return [e["text"] for e in s.events("note")]


def priv(cmd, extra="", timeout=12):
    mid = s.send(BOT, f"/{cmd} {C}{extra}")
    msgs = s.wait(BOT, mid, timeout=timeout) if mid else []
    return mid, (msgs[0] if msgs else None)


def last_id(m):
    g = re.search(r"id=(\d+)", m["text"]) if m else None
    return int(g.group(1)) if g else None


try:
    mid, m = priv("cinfo")
    s.check("get_chat on a channel: type channel, title, member count",
            m and "type=channel" in m["text"] and "title=ExGram Tests" in m["text"] and "count=" in m["text"], m and m["text"])

    mid, m = priv("cpost")
    pid = last_id(m)
    created.add(pid)
    s.check("bot posts text in the channel", m and m["text"].startswith("cpost ok"), m and m["text"])
    msgs = s.latest(C, 5)
    s.check("post is visible to the user in the channel", any(x["id"] == pid and x["text"] == "channel post one" for x in msgs),
            [x["text"] for x in msgs])

    mid, m = priv("cphoto")
    created.add(last_id(m))
    msgs = s.latest(C, 5)
    s.check("bot posts a photo with caption", m and m["text"].startswith("cphoto ok")
            and any(x["media"] == "MessageMediaPhoto" and x["text"] == "channel photo" for x in msgs), m and m["text"])

    mid, m = priv("cedit", timeout=15)
    eid = last_id(m)
    created.add(eid)
    time.sleep(2)
    msgs = s.latest(C, 8)
    s.check("bot edits its channel post", m and m["text"].startswith("cedit ok")
            and any(x["id"] == eid and x["text"] == "after edit" and x["edit_date"] for x in msgs), m and m["text"])

    mid, m = priv("cdel", timeout=15)
    s.check("bot deletes its channel post", m and m["text"] == "cdel {:ok, true}", m and m["text"])
    time.sleep(1)
    s.check("deleted post is gone", all(x["text"] != "channel to delete" for x in s.latest(C, 10)))

    # owner posts in the channel: the bot, as admin, gets channel_post updates
    r = s.tg("send", "--to", str(C), "--text", "owner post in channel")
    opid = r["data"]["sent"]["id"] if r["ok"] else None
    created.add(opid)
    s.check("tglab send --to <channel id> works", r["ok"], r)
    cp = s.until(lambda: [n for n in notes() if n.startswith("channel_post") and "owner post in channel" in n])
    s.check("channel_post update reaches the bot with chat type channel, sender_chat and no from",
            cp and "chat_type=channel" in cp[-1] and "from=nil" in cp[-1] and f"sender_chat={C}" in cp[-1], cp[-1:])
    ups = s.updates("channel_post")
    s.check("channel_post update shape: update key and chat id", ups and ups[-1]["channel_post"]["chat"]["id"] == C, ups[-1:])

    # forward and copy, private <-> channel
    mid = s.send(BOT, f"/cforward {C}")
    time.sleep(10)
    out = [x for x in s.latest(BOT, 10) if x["id"] > mid and (x["text"] or "").startswith("cforward ")]
    ids = [int(x) for x in out[0]["text"].split()[1:]] if out and "ERR" not in out[0]["text"] else []
    fnotes = [n for n in notes() if n.startswith("cforward ")]
    s.check("forward_message and copy_message private->channel and channel->private all succeed",
            len(ids) == 4 and all(isinstance(i, int) for i in ids), fnotes[-1:] or out[:1])
    if fnotes:
        for g in re.findall(r"post=(\d+)", fnotes[-1]):
            created.add(int(g))
    msgs = s.latest(C, 8)
    s.check("channel shows the forwarded and the copied user message",
            sum(1 for x in msgs if x["text"] == f"/cforward {C}") >= 2, [x["text"] for x in msgs])
    priv_msgs = s.latest(BOT, 8)
    s.check("private chat shows the forwarded and copied channel post",
            sum(1 for x in priv_msgs if x["text"] == "to forward from channel") >= 2, [x["text"] for x in priv_msgs])
finally:
    # collect every message id the bot created in the channel, then delete them all in one call
    for e in s.events("request"):
        if e.get("actor") == "bot" and e["ok"] and isinstance(e.get("result"), dict):
            if isinstance(e["args"], dict) and e["args"].get("chat_id") == C and e["method"] in ("sendMessage", "sendPhoto", "forwardMessage", "copyMessage"):
                created.add(e["result"].get("message_id"))
    created.discard(None)
    if created:
        mid = s.send(BOT, f"/cclean {C} {','.join(str(i) for i in sorted(created))}")
        ok = s.wait(BOT, mid, timeout=15) if mid else []
        s.check("delete_messages cleans the channel", ok and ok[0]["text"] == "cclean {:ok, true}", ok[:1])
    leftover = [x["id"] for x in s.latest(C, 20) if x["id"] in created]
    s.check("channel has none of the test messages left", not leftover, leftover)
    s.finish()
