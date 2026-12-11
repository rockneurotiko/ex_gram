"""Offline self-check for tglab: no network, no session, no credentials.

Covers the parts that must be right before any live run: FloodWait retry and
give-up, send pacing, redaction of personal data, and serialization of real
Telethon TL requests into evidence lines.
"""
import asyncio
import json
import pathlib
import sys
import os
import tempfile
import time
import types as pytypes

TMP = tempfile.mkdtemp(prefix="tglab-selfcheck-")
os.environ["TGLAB_STATE"] = TMP + "/state"
os.environ["TGLAB_RUNS"] = TMP + "/runs"
os.environ["TGLAB_RUN"] = "selfcheck"
for k in ("TEST_SESSION", "TEST_API_ID", "TEST_API_HASH"):
    os.environ.pop(k, None)
# tglab loads the env file when imported, so it must not be the root .env: importing it below
# would otherwise put the session and the api credentials back. An inherited state directory
# would also win over the temporary one.
os.environ["LAB_ENV_FILE"] = TMP + "/no-such-file.env"
for k in ("LAB_STATE_DIR", "LAB_ROOT"):
    os.environ.pop(k, None)

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import tglab  # noqa: E402
from telethon import errors, functions  # noqa: E402


class FakeSession:
    server_address = None


class FakeClient:
    """Stands in for TelegramClient: _call replays a scripted list of outcomes."""

    def __init__(self, outcomes):
        self.outcomes = list(outcomes)
        self.calls = 0
        self.session = FakeSession()

    async def _call(self, sender, request, ordered=False, flood_sleep_threshold=None):
        self.calls += 1
        out = self.outcomes.pop(0)
        if isinstance(out, Exception):
            raise out
        return out


def make_lab(home, **kw):
    args = pytypes.SimpleNamespace(
        min_interval=kw.get("min_interval", 0.0),
        max_flood_wait=kw.get("max_flood_wait", 60), flood_retries=kw.get("flood_retries", 2),
    )
    os.environ["TGLAB_RUN"] = f"selfcheck-{time.monotonic_ns()}"
    os.environ["TGLAB_STATE"] = tempfile.mkdtemp(dir=TMP)  # fresh pacing lock per lab
    run = tglab.Run("selfcheck")
    return tglab.Lab(run, args), run


def events_of(run):
    return [json.loads(l) for l in (run.dir / "tglab.jsonl").read_text().splitlines()]


async def check_flood_retry_then_success(home):
    lab, run = make_lab(home)
    client = FakeClient([errors.FloodWaitError(request=None, capture=0), "ok"])
    lab._traced_call(client)
    orig_sleep = asyncio.sleep
    waits = []

    async def fake_sleep(s):
        waits.append(s)

    asyncio.sleep = fake_sleep
    try:
        res = await client._call(None, functions.users.GetUsersRequest(id=[]))
    finally:
        asyncio.sleep = orig_sleep
    assert res == "ok", res
    assert client.calls == 2
    assert waits and waits[0] >= 1, waits  # FloodWaitError(capture=0) still sleeps the minimum 1s + 1
    kinds = [e["event"] for e in events_of(run)]
    assert "flood_wait" in kinds and kinds.count("rpc") == 2, kinds


async def check_flood_gives_up_over_threshold(home):
    lab, run = make_lab(home, max_flood_wait=5)
    err = errors.FloodWaitError(request=None, capture=0)
    err.seconds = 3600  # far beyond max_flood_wait: must raise, never sleep an hour
    client = FakeClient([err])
    lab._traced_call(client)
    raised = None
    try:
        await client._call(None, functions.users.GetUsersRequest(id=[]))
    except errors.FloodWaitError as e:
        raised = e
    assert raised is not None and raised.seconds == 3600
    assert client.calls == 1
    evs = events_of(run)
    assert not any(e["event"] == "flood_wait" for e in evs), "must not schedule a sleep over the threshold"


async def check_send_pacing(home):
    lab, run = make_lab(home, min_interval=0.5)
    client = FakeClient(["a", "b"])
    lab._traced_call(client)
    req = functions.messages.SendMessageRequest(peer="me", message="hi", random_id=1)
    await client._call(None, req)
    await client._call(None, req)
    paces = [e for e in events_of(run) if e["event"] == "pace"]
    assert len(paces) == 1 and 0 < paces[0]["sleep_s"] <= 0.5, paces


class FakeHistory:
    """Replays a fixed message list through get_messages, honouring min_id, limit and reverse."""

    def __init__(self, msgs):
        self.msgs = msgs
        self.calls = 0

    async def get_messages(self, chat, limit=100, min_id=0, reverse=False):
        self.calls += 1
        newer = [m for m in self.msgs if m.id > min_id]
        return newer[:limit] if reverse else newer[-limit:]


def msg(mid, sender=1, out=False):
    return pytypes.SimpleNamespace(id=mid, sender_id=sender, out=out)


async def check_wait_new(home):
    # Two replies after the question, in ascending order: waiting for one returns the first.
    client = FakeHistory([msg(100), msg(101), msg(102)])
    got = await tglab.wait_new(client, "chat", 100, timeout=1, count=1, from_id=None, poll=0.01)
    assert [m.id for m in got] == [101], [m.id for m in got]

    # The owner's own messages do not count, and a sender filter keeps only that sender.
    sent = [msg(200)] + [msg(i, out=True) for i in range(201, 260)] + [msg(260, sender=2)]
    client = FakeHistory(sent)
    got = await tglab.wait_new(client, "chat", 200, timeout=1, count=1, from_id=2, poll=0.01)
    assert [m.id for m in got] == [260], [m.id for m in got]

    # A history of rejected messages must not hold the wait past its deadline, and it is
    # scanned a page at a time rather than a message at a time.
    started = time.monotonic()
    client = FakeHistory([msg(i, out=True) for i in range(300, 800)])
    got = await tglab.wait_new(client, "chat", 300, timeout=0.2, count=1, from_id=None, poll=0.01)
    assert got == [], got
    assert time.monotonic() - started < 1.0
    assert client.calls <= 100, client.calls


def check_redaction_and_serialization(home):
    os.environ["TGLAB_RUN"] = "selfcheck-redact"
    run = tglab.Run("selfcheck")
    req = functions.messages.SendMessageRequest(peer="me", message="hello", random_id=7)
    run.rpc("SendMessageRequest", req, {"ok": True}, time.monotonic(), ok=True)
    line = json.loads((run.dir / "tglab.jsonl").read_text().splitlines()[-1])
    assert line["request"]["message"] == "hello", line["request"]
    assert "_" in line["request"] and "SendMessageRequest" in line["request"]["_"], line["request"]

    cb = functions.messages.GetBotCallbackAnswerRequest(peer="me", msg_id=3, data=bytes.fromhex("0a0b"))
    run.rpc("GetBotCallbackAnswerRequest", cb, {}, time.monotonic(), ok=True)
    cb_line = json.loads((run.dir / "tglab.jsonl").read_text().splitlines()[-1])
    assert cb_line["request"]["data"] == {"_bytes_hex": "0a0b"}, cb_line["request"]

    secret = {"phone": "+4915112345678", "password": "hunter2", "nested": [{"phone_code": "12345"}], "keep": 1}
    red = tglab.redact(secret)
    assert red == {"phone": "<redacted>", "password": "<redacted>", "nested": [{"phone_code": "<redacted>"}], "keep": 1}, red


def check_no_session_is_clean_json(home):
    os.environ["TGLAB_RUN"] = "selfcheck-nosession"
    os.environ["TGLAB_STATE"] = tempfile.mkdtemp(dir=TMP)
    os.environ["TEST_API_ID"], os.environ["TEST_API_HASH"] = "1", "x" * 32
    rc = tglab.main(["list", "--chat", "@nobody"])
    assert rc == tglab.EXIT["not_authorized"], rc
    os.environ.pop("TEST_API_ID"), os.environ.pop("TEST_API_HASH")
    rc = tglab.main(["me"])
    assert rc == tglab.EXIT["credentials"], rc


async def main():
    home = tempfile.mkdtemp(prefix="tglab-selfcheck-")
    checks = [
        ("flood retry then success", lambda: check_flood_retry_then_success(home)),
        ("flood over threshold raises", lambda: check_flood_gives_up_over_threshold(home)),
        ("send pacing", lambda: check_send_pacing(home)),
        ("wait_new paging", lambda: check_wait_new(home)),
    ]
    results = {}
    for name, fn in checks:
        await fn()
        results[name] = "pass"
    check_redaction_and_serialization(home)
    results["redaction + TL serialization"] = "pass"
    results["async checks"] = "pass"
    return results


if __name__ == "__main__":
    results = asyncio.run(main())
    # main() owns an event loop, so the CLI entry point (which calls asyncio.run) runs outside it.
    check_no_session_is_clean_json(tempfile.mkdtemp(prefix="tglab-nosession-"))
    results["no-session exit code"] = "pass"
    print(json.dumps({"ok": True, "checks": results}, indent=2))
