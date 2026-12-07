#!/usr/bin/env python3
"""Stickers: receive, resend by file_id, upload, public set lookup, and set management.

Usage: python3 lab/examples/stickers.py [--lib master|default|<path>]
The management half creates, edits and deletes a throwaway set owned by the owner
(lab_sticker_by_<bot username>); it is deleted in every outcome.
"""
import json
import subprocess
import tempfile
import time

import stickergen
from harness import BOT, LAB, Scenario

SET = "lab_sticker_by_" + BOT[1:]
tmp = tempfile.mkdtemp(prefix="lab-stickers-")
png1 = stickergen.png(f"{tmp}/a.png", (220, 40, 40))
png2 = stickergen.png(f"{tmp}/b.png", (40, 160, 60))
webp1 = stickergen.webp(f"{tmp}/s1.webp", (40, 120, 220))

s = Scenario("stickers")
s.start_bot("sticker_bot.ex", "StickerBot", secs=500, allowed=["message"])


def notes():
    return [e["text"] for e in s.events("note")]


def step(label):
    return next((n for n in notes() if n.startswith(f"step {label}:")), None)


def cmd(text, prefix, wait=10):
    mid = s.send(BOT, text)
    if not mid:
        return None  # a failed send must not let an older reply satisfy the check
    time.sleep(wait)
    return next((m for m in s.latest(BOT, 10) if m["id"] > mid and (m["text"] or "").startswith(prefix)), None)


try:
    # a sticker from the user
    r = s.tg("send", "--to", BOT, "--sticker", webp1, "--alt", "🙂")
    s.check("tglab send --sticker delivers a document with the sticker attribute", r["ok"] and r["data"]["sent"]["media"] == "MessageMediaDocument", r)
    time.sleep(3)
    ups = s.updates("message")
    d = [u for u in ups if u["message"].get("document") or u["message"].get("sticker")]
    s.check("a webp uploaded by the user without a set reaches the bot as document or sticker", bool(d), [list(u["message"]) for u in ups])
    s.note("uploaded webp arrives as: " + ("sticker" if d and d[-1]["message"].get("sticker") else "document"))
    r = s.tg("send", "--to", BOT, "--sticker-set", "AnimatedEmojies:0")
    s.check("tglab send --sticker-set sends a set sticker", r["ok"], r)
    got = s.until(lambda: [u for u in s.updates("message") if u["message"].get("sticker")])
    s.check("bot receives {:message, %{sticker: ...}} with file_id and type", got and got[-1]["message"]["sticker"].get("file_id")
            and got[-1]["message"]["sticker"].get("type") == "regular", got[-1:])
    n = s.until(lambda: [x for x in notes() if x.startswith("resend by file_id")])
    s.check("send_sticker by file_id resends the same sticker", n and n[-1].startswith("resend by file_id ok"), n[-1:])
    msgs = s.latest(BOT, 6)
    s.check("user sees the bot's answer text and the resent sticker",
            any((m["text"] or "").startswith("got sticker") for m in msgs) and sum(1 for m in msgs if not m["out"] and m["media"] == "MessageMediaDocument") >= 1, [m["media"] for m in msgs])

    # uploads
    m = cmd(f"/upload {webp1}", "upload")
    s.check("send_sticker with {:file, path} and {:file_content, bin, name} (webp)", m and m["text"] == "upload ok ok", m and m["text"])

    # public set
    m = cmd("/set AnimatedEmojies", "set ")
    s.check("get_sticker_set for a public set", m and m["text"].startswith("set name=AnimatedEmojies count="), m and m["text"])

    # management
    subprocess.run([str(LAB / "bin" / "lab"), "call", "test", "delete_sticker_set", f'["{SET}"]'], capture_output=True)  # stale
    m = cmd(f"/mgmt {png1} {png2}", "mgmt done", wait=45)
    s.check("mgmt flow finished", m is not None)
    for label in ("file_content", "file"):
        got = step(f"nested {label} in InputSticker")
        s.check(f"create_new_sticker_set with {{:{label}, ...}} inside InputSticker", got is not None and got.endswith("{:ok, true}"), got)
    for label, expect in [
        ("upload_sticker_file", "{:ok, true}"),
        ("create_new_sticker_set", "{:ok, true}"),
        ("get_sticker_set after create", "{:ok, 1}"),
        ("add_sticker_to_set", "{:ok, true}"),
        ("get_sticker_set after add", '{:ok, ["🙂", "😀"]}'),
        ("set_sticker_position_in_set", "{:ok, true}"),
        ("get_sticker_set after move", '{:ok, ["😀", "🙂"]}'),
        ("set_sticker_set_title", "{:ok, true}"),
        ("get_sticker_set after title", '{:ok, "Lab set renamed"}'),
        ("delete_sticker_from_set", "{:ok, true}"),
        ("get_sticker_set after delete", "{:ok, 1}"),
        ("delete_sticker_set", "{:ok, true}"),
    ]:
        got = step(label)
        s.check(label, got is not None and got.endswith(": " + expect), got)
    got = step("get_sticker_set after delete_sticker_set")
    s.check("set is gone after delete_sticker_set", got and "gone:" in got, got)
finally:
    r = subprocess.run([str(LAB / "bin" / "lab"), "call", "test", "delete_sticker_set", f'["{SET}"]'], capture_output=True, text=True)
    left = subprocess.run([str(LAB / "bin" / "lab"), "call", "test", "get_sticker_set", f'["{SET}"]'], capture_output=True, text=True)
    # Only the missing-set answer proves the cleanup worked: an authorization, rate-limit or
    # transport error would otherwise be read as the set being gone.
    missing = "STICKERSET_INVALID" in left.stdout or "STICKERSET_NOT_FOUND" in left.stdout
    s.check("cleanup: throwaway set does not exist", '"ok":false' in left.stdout and missing, left.stdout[:200])
    s.finish()
