#!/usr/bin/env python3
"""tglab: drive the owner's Telegram user account from a shell, one JSON object per line.

Every invocation prints exactly one final JSON object on stdout:
  {"ok": true,  "cmd": ..., "run_id": ..., "duration_ms": ..., "evidence": ..., "data": {...}}
  {"ok": false, "cmd": ..., "run_id": ..., "duration_ms": ..., "evidence": ..., "error": {"type", "message", ...}}
and appends every step (RPC request/response as JSON, timings, flood waits) to
lab/runs/<run_id>/tglab.jsonl (directory override: TGLAB_RUNS, run id: TGLAB_RUN).
Exit codes: 0 ok, 1 error, 2 usage, 3 not authorized, 4 timeout, 5 flood or peer
limit, 6 missing API credentials.

Credentials come from the root .env or the process environment: TEST_API_ID and
TEST_API_HASH, plus either a TEST_SESSION session string or the session file under
lab/tglab/.state (mode 600). No credential value is ever printed: named secret keys
are redacted in evidence lines and long secret values are scrubbed from every JSON
line on the way out.
"""
import argparse
import asyncio
import datetime as dt
import fcntl
import json
import os
import pathlib
import re
import secrets
import socket
import sys
import time

import telethon
from telethon import TelegramClient, errors, events, functions, types
from telethon import utils
from telethon.sessions import StringSession

EXIT = {"ok": 0, "error": 1, "usage": 2, "not_authorized": 3, "timeout": 4, "limit": 5, "credentials": 6}
# Production DC 2 (address as published in Telethon/Pyrogram sources).
DC = "149.154.167.51"
DC_PORT = int(os.environ.get("TGLAB_DC_PORT", "443"))
SEND_RPCS = ("SendMessageRequest", "SendMediaRequest", "SendMultiMediaRequest", "GetBotCallbackAnswerRequest",
             "SendInlineBotResultRequest", "EditAdminRequest")
MAX_RPC_BYTES = 256_000
REDACT_KEYS = {"phone", "phone_number", "phone_code", "phone_code_hash", "password",
               "api_id", "api_hash", "session", "token"}
SECRET_ENV_KEYS = ("TEST_API_HASH", "TEST_SESSION", "TEST_BOT_TOKEN", "TEST_SECRETARY_BOT_TOKEN")

HERE = pathlib.Path(__file__).resolve().parent  # lab/tglab
ROOT = HERE.parent.parent                      # repo root


def load_dotenv(path):
    """Merge KEY=VALUE lines from the root .env into the environment, never printing them."""
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError:
        return
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        key = key.strip()
        value = value.strip().strip('"').strip("'")
        if key and key not in os.environ:
            os.environ[key] = value


ENV_FILE = ROOT / (os.environ.get("LAB_ENV_FILE") or ".env")
load_dotenv(ENV_FILE)


def state_dir():
    return pathlib.Path(os.environ.get("LAB_STATE_DIR") or os.environ.get("TGLAB_STATE") or HERE / ".state")


def runs_dir():
    return pathlib.Path(os.environ.get("TGLAB_RUNS") or ROOT / "lab" / "runs")


def session_file():
    return state_dir() / "session.session"


def redact(obj):
    """Blank personal data and login secrets before they reach evidence files."""
    if isinstance(obj, dict):
        return {k: ("<redacted>" if k in REDACT_KEYS and v else redact(v)) for k, v in obj.items()}
    if isinstance(obj, list):
        return [redact(x) for x in obj]
    return obj


def scrub(s):
    """Remove actual secret values from any serialized line, whatever key they hid under."""
    for key in SECRET_ENV_KEYS:
        value = os.environ.get(key)
        if value and len(value) >= 8:
            s = s.replace(value, "<redacted>")
    return s


def now_iso():
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec="milliseconds")


def ser(obj):
    """JSON default: TL objects -> dict via to_dict, bytes -> hex, datetimes -> ISO."""
    if hasattr(obj, "to_dict"):
        return obj.to_dict()
    if isinstance(obj, (bytes, bytearray)):
        return {"_bytes_hex": bytes(obj).hex()}
    if isinstance(obj, dt.datetime):
        return obj.isoformat()
    if isinstance(obj, (set, frozenset)):
        return list(obj)
    return str(obj)


def dumps(obj):
    return scrub(json.dumps(obj, ensure_ascii=False, default=ser))


class JsonParser(argparse.ArgumentParser):
    """argparse errors must be JSON too, so agents never parse prose."""

    def error(self, message):
        print(dumps({"ok": False, "cmd": None, "error": {"type": "usage", "message": message}}))
        sys.exit(EXIT["usage"])


class Run:
    """One CLI invocation: owns the evidence file for its run id."""

    def __init__(self, cmd):
        self.cmd = cmd
        run_id = os.environ.get("TGLAB_RUN") or \
            f"{dt.datetime.now(dt.timezone.utc).strftime('%Y%m%dT%H%M%S')}_{cmd}_{secrets.token_hex(2)}"
        if not re.fullmatch(r"[A-Za-z0-9._-]{1,64}", run_id):
            raise ValueError("TGLAB_RUN must match [A-Za-z0-9._-], 1 to 64 chars")
        self.run_id = run_id
        self.dir = runs_dir() / run_id
        self.dir.mkdir(parents=True, exist_ok=True)
        self.path = self.dir / "tglab.jsonl"
        self.events = self.path.open("a", encoding="utf-8")
        self.t0 = time.monotonic()

    def event(self, kind, **fields):
        line = {"ts": now_iso(), "event": kind, **fields}
        self.events.write(dumps(line) + "\n")
        self.events.flush()

    def rpc(self, name, request, result, m0, ok):
        # Redacted before truncating: redact() cannot descend into the head string, so a
        # personal field past the cap would stay readable in tglab.jsonl. The intermediate
        # serialization is unscubbed so it always parses; dumps() scrubs the result below.
        body = dumps(redact(json.loads(json.dumps(result, default=ser)))) if ok else None
        if ok and body and len(body) > MAX_RPC_BYTES:
            body = dumps({"truncated": True, "bytes": len(body), "head": body[:MAX_RPC_BYTES]})
        self.event(
            "rpc",
            rpc=name,
            ok=ok,
            ms=round((time.monotonic() - m0) * 1000, 1),
            request=redact(json.loads(dumps(request))),
            response=redact(json.loads(body)) if ok and body else None,
            error=None if ok else {"type": type(result).__name__, "message": str(result)},
        )

    def finish(self, ok, cmd_data=None, error=None):
        out = {"ok": ok, "cmd": self.cmd, "run_id": self.run_id,
               "duration_ms": round((time.monotonic() - self.t0) * 1000, 1), "evidence": str(self.path)}
        out.update({"data": cmd_data} if ok else {"error": error})
        self.event("result", **out)
        print(dumps(out), flush=True)
        self.events.close()
        return out


def fail(run, etype, message, code=EXIT["error"], **extra):
    err = {"type": etype, "message": message, **extra}
    run.finish(False, error=err)
    return code


class Pace:
    """Cross-process send pacing: one flock-protected timestamp under .state.

    The gap sleep happens while holding the lock, so concurrent agent processes
    queue up instead of each assuming it is the only sender.
    """

    def __init__(self, min_interval):
        self.min_interval = min_interval
        state_dir().mkdir(parents=True, exist_ok=True)
        self.path = state_dir() / "pace.lock"
        os.close(os.open(self.path, os.O_RDWR | os.O_CREAT, 0o600))

    def wait(self):  # blocking; run in a worker thread so the event loop stays free
        fd = os.open(self.path, os.O_RDWR | os.O_CREAT, 0o600)
        gap = 0.0
        try:
            os.chmod(self.path, 0o600)
            fcntl.flock(fd, fcntl.LOCK_EX)
            try:
                try:
                    last = float(os.read(fd, 64) or 0)
                except ValueError:
                    last = 0.0
                gap = self.min_interval - (time.time() - last)
                if gap > 0:
                    time.sleep(gap)
                os.lseek(fd, 0, os.SEEK_SET)
                os.ftruncate(fd, 0)
                os.write(fd, f"{time.time():.3f}".encode())
            finally:
                fcntl.flock(fd, fcntl.LOCK_UN)
        finally:
            os.close(fd)
        return max(gap, 0.0)


class Lab:
    """Holds the client and the traced RPC layer (FloodWait retries, pacing, evidence)."""

    def __init__(self, run, args):
        self.run = run
        self.args = args
        self.client = None
        self.pace = Pace(args.min_interval)

    def _traced_call(self, client):
        orig = client._call
        run, lab = self.run, self

        async def traced(sender, request, ordered=False, flood_sleep_threshold=None):
            name = type(request).__name__
            attempt = 0
            while True:
                # Inside the loop: a retry after a flood wait is a send of its own and must
                # respect the same interval.
                if name in SEND_RPCS:
                    gap = await asyncio.to_thread(lab.pace.wait)
                    if gap > 0:
                        run.event("pace", rpc=name, sleep_s=round(gap, 3))
                m0 = time.monotonic()
                try:
                    res = await orig(sender, request, ordered=ordered, flood_sleep_threshold=0)
                    run.rpc(name, request, res, m0, ok=True)
                    return res
                except errors.FloodWaitError as e:
                    run.rpc(name, request, e, m0, ok=False)
                    attempt += 1
                    if e.seconds > self.args.max_flood_wait or attempt > self.args.flood_retries:
                        raise
                    run.event("flood_wait", rpc=name, seconds=e.seconds, attempt=attempt)
                    await asyncio.sleep(e.seconds + 1)
                except Exception as e:
                    run.rpc(name, request, e, m0, ok=False)
                    raise

        client._call = traced

    def api_credentials(self):
        api_id = os.environ.get("TEST_API_ID", "").strip()
        api_hash = os.environ.get("TEST_API_HASH", "").strip()
        if not (api_id and api_hash):
            raise Credentials(f"TEST_API_ID and TEST_API_HASH are not set in {ENV_FILE}; run lab/bin/doctor")
        if not api_id.isdigit():
            raise Credentials("TEST_API_ID is not a number; run lab/bin/doctor")
        return int(api_id), api_hash

    def file_client(self):
        """Client bound to the session file under .state (used by the login commands)."""
        api_id, api_hash = self.api_credentials()
        state_dir().mkdir(parents=True, exist_ok=True)
        path = session_file()
        client = TelegramClient(str(path), api_id, api_hash, flood_sleep_threshold=0,
                                device_model="tglab", system_version="lab", app_version=telethon.__version__)
        if not client.session.server_address:
            client.session.set_dc(2, DC, DC_PORT)
        self._traced_call(client)
        return client, path

    async def open(self, need_auth=True):
        api_id, api_hash = self.api_credentials()
        str_sess = os.environ.get("TEST_SESSION", "").strip()
        if str_sess:
            session, source = StringSession(str_sess), "TEST_SESSION"
        else:
            path = session_file()
            if need_auth and not path.exists():
                raise NotAuthorized(f"no session file at {path}; run lab/bin/doctor; the human logs in with: tglab login-start --phone <number>")
            session, source = str(path), "file"
        self.client = TelegramClient(session, api_id, api_hash, flood_sleep_threshold=0,
                                     device_model="tglab", system_version="lab", app_version=telethon.__version__)
        if not self.client.session.server_address:
            self.client.session.set_dc(2, DC, DC_PORT)
        self._traced_call(self.client)
        await self.client.connect()
        if source == "file" and session_file().exists():
            os.chmod(session_file(), 0o600)
        if need_auth and not await self.client.is_user_authorized():
            await self.client.disconnect()
            raise NotAuthorized("session is not logged in; run lab/bin/doctor; the human logs in with: tglab login-start --phone <number>")
        self.run.event("connected", session_source=source, dc=str(self.client.session.server_address))
        return self.client, source

    async def close(self):
        if self.client:
            await self.client.disconnect()
            self.client = None


class NotAuthorized(Exception):
    pass


class Credentials(Exception):
    pass


def ent(s):
    """'@name', 'me', or a numeric id (as int). Numeric ids only resolve if Telethon has seen the peer."""
    return int(s) if s.lstrip("-").isdigit() else s


def msg_view(m):
    """Compact message summary for agents; the full TL object is in tglab.jsonl."""
    markup = m.reply_markup
    kind = type(markup).__name__ if markup else None
    rows = None
    if markup and hasattr(markup, "rows"):
        rows = [[b.text for b in r.buttons] for r in markup.rows]
    return {
        "id": m.id, "date": m.date.isoformat() if m.date else None, "out": bool(m.out),
        "sender_id": m.sender_id, "text": m.message, "edit_date": m.edit_date.isoformat() if m.edit_date else None,
        "media": type(m.media).__name__ if m.media else None, "markup": kind, "buttons": rows,
    }


def find_callback_data(msg, text=None, index=None):
    """Resolve an inline button to its callback bytes, by label or row,col index."""
    markup = getattr(msg, "reply_markup", None)
    rows = getattr(markup, "rows", None) if markup else None
    if not rows:
        raise LookupError("message has no inline keyboard; pass --data with the callback hex instead")
    if index is not None:
        r, c = (int(x) for x in index.split(","))
        try:
            button = rows[r].buttons[c]
        except (IndexError, ValueError):
            raise LookupError(f"no button at index {index}") from None
    else:
        button = next((b for row in rows for b in row.buttons if b.text == text), None)
        if button is None:
            raise LookupError(f"no button with text {text!r}")
    data = getattr(getattr(button, "type", None), "data", None)
    if data is None:
        raise LookupError("that button has no callback_data; use press for reply-keyboard buttons")
    return data


def require_text(a):
    if sum(x is not None for x in (a.text, a.file, a.sticker, a.sticker_set)) != 1:
        raise ValueError("send needs exactly one of --text, --file, --sticker, --sticker-set")


ADMIN_RIGHTS = ("change_info", "post_messages", "edit_messages", "delete_messages", "ban_users",
                "invite_users", "pin_messages", "add_admins", "manage_call", "anonymous")


def dialog_type(e):
    if isinstance(e, types.User):
        return "bot" if e.bot else "private"
    if isinstance(e, types.Channel):
        return "channel" if e.broadcast else "supergroup"
    return "group"


# ---------- commands: each returns the data dict to print ----------

async def cmd_doctor(lab, a):
    api_ok = bool(os.environ.get("TEST_API_ID", "").strip() and os.environ.get("TEST_API_HASH", "").strip())
    str_sess = bool(os.environ.get("TEST_SESSION", "").strip())
    file_sess = session_file().exists()
    st = {}
    try:
        with socket.create_connection((DC, DC_PORT), timeout=5):
            st["tcp_prod"] = "open"
    except OSError as e:
        st["tcp_prod"] = f"error: {e}"
    return {
        "python": sys.version.split()[0], "telethon": telethon.__version__,
        "credentials_present": api_ok,
        "session": {"source": "TEST_SESSION" if str_sess else ("file" if file_sess else None),
                    "present": str_sess or file_sess},
        "state_dir": str(state_dir()), "runs_dir": str(runs_dir()),
        "min_interval": a.min_interval, "network": st,
    }


async def cmd_login_start(lab, a):
    # Phone + code request. The code arrives in the account's Telegram app, nowhere else.
    client, path = lab.file_client()
    lab.client = client
    await client.connect()
    try:
        sent = await client.send_code_request(a.phone)
    finally:
        await client.disconnect()
    code_hash = getattr(sent, "phone_code_hash", None)
    if not code_hash:
        return {"logged_in": True, "next": "no login pending; run: tglab me"}
    state = state_dir() / "login.json"
    state.write_text(json.dumps({"phone": a.phone, "hash": code_hash}), encoding="utf-8")
    os.chmod(state, 0o600)
    os.chmod(path, 0o600)
    return {"code_type": type(sent.type).__name__, "next": "tglab login-finish --code <code>"}


async def cmd_login_finish(lab, a):
    state_path = state_dir() / "login.json"
    if not state_path.exists():
        raise NotAuthorized("no pending login; run: tglab login-start --phone <number> first")
    st = json.loads(state_path.read_text(encoding="utf-8"))
    client, path = lab.file_client()
    lab.client = client
    await client.connect()
    try:
        try:
            # No sign-up path: Telethon 1.46 raises ValueError from sign_up() because
            # third-party applications may not register numbers. A number without an
            # account is reported by PhoneNumberUnoccupiedError instead.
            me = await client.sign_in(phone=st["phone"], code=a.code, phone_code_hash=st["hash"])
        except errors.PhoneNumberUnoccupiedError:
            raise NotAuthorized(
                f"no Telegram account for {st['phone']}; the lab logs in to an existing one, it does not sign up"
            ) from None
        except errors.SessionPasswordNeededError:
            pw = sys.stdin.readline().rstrip("\n") if a.password_stdin else None
            if not pw:
                raise NotAuthorized("2FA password required: pipe it on stdin with --password-stdin")
            me = await client.sign_in(password=pw)
    finally:
        await client.disconnect()
    state_path.unlink(missing_ok=True)
    os.chmod(path, 0o600)
    return {"id": me.id, "username": me.username, "first_name": me.first_name}


async def cmd_me(lab, a):
    client, _ = await lab.open()
    try:
        me = await client.get_me()
        return {"id": me.id, "username": me.username, "first_name": me.first_name}
    finally:
        await lab.close()


async def cmd_send(lab, a):
    require_text(a)
    client, _ = await lab.open()
    try:
        entity = ent(a.to)
        if a.sticker_set:  # a sticker that belongs to a set, as a client's sticker picker sends it
            name, _, idx = a.sticker_set.partition(":")
            res = await client(functions.messages.GetStickerSetRequest(types.InputStickerSetShortName(name), 0))
            m = await client.send_file(entity, res.documents[int(idx or 0)], reply_to=a.reply_to)
        elif a.sticker:
            tgs = a.sticker.lower().endswith(".tgs")
            attrs = [types.DocumentAttributeSticker(alt=a.alt, stickerset=types.InputStickerSetEmpty()),
                     types.DocumentAttributeImageSize(512, 512)]
            m = await client.send_file(entity, a.sticker, force_document=True, attributes=attrs,
                                       mime_type="application/x-tgsticker" if tgs else "image/webp",
                                       reply_to=a.reply_to)
        elif a.file:
            m = await client.send_file(entity, a.file, caption=a.caption, force_document=a.as_document,
                                       reply_to=a.reply_to)
        else:
            m = await client.send_message(entity, a.text, reply_to=a.reply_to, parse_mode=None)
        return {"sent": msg_view(m)}
    finally:
        await lab.close()


async def wait_new(client, chat, after, timeout, count, from_id, poll):
    deadline = time.monotonic() + timeout
    found, seen = [], set()
    while time.monotonic() < deadline and len(found) < count:
        # Page backwards from the newest: one request returns at most 100 messages, and a
        # fixed page would hand back the same newest ones on every poll. max_id starts at 0,
        # Telethon's "no upper bound", because it compares it as a number.
        newest = 0
        while len(found) < count:
            msgs = await client.get_messages(chat, limit=min(100, count - len(found)),
                                             min_id=after, max_id=newest)
            if not msgs:
                break
            for m in sorted(msgs, key=lambda x: x.id):
                if m.id in seen or m.out or (from_id and m.sender_id != from_id):
                    continue
                seen.add(m.id)
                found.append(m)
                if len(found) >= count:
                    break
            newest = min(m.id for m in msgs)
        if len(found) < count:
            await asyncio.sleep(poll)
    # Pages are walked newest first, so the result is put back in arrival order.
    return sorted(found, key=lambda m: m.id)


async def cmd_wait(lab, a):
    client, _ = await lab.open()
    try:
        chat = ent(a.chat)
        found = await wait_new(client, chat, a.after, a.timeout, a.count, a.from_id, a.poll)
        if len(found) < a.count:
            raise TimeoutError(f"got {len(found)}/{a.count} incoming messages after id {a.after} in {a.timeout}s")
        return {"messages": [msg_view(m) for m in found]}
    finally:
        await lab.close()


async def cmd_list(lab, a):
    client, _ = await lab.open()
    try:
        msgs = await client.get_messages(ent(a.chat), limit=a.limit)
        return {"messages": [msg_view(m) for m in msgs]}
    finally:
        await lab.close()


async def cmd_history(lab, a):
    client, _ = await lab.open()
    try:
        out = pathlib.Path(a.out)
        out.parent.mkdir(parents=True, exist_ok=True)
        n = 0
        with out.open("w", encoding="utf-8") as f:
            async for m in client.iter_messages(ent(a.chat), limit=a.limit):
                f.write(dumps({"raw": m.to_dict(), "view": msg_view(m)}) + "\n")
                n += 1
        return {"file": str(out), "messages": n}
    finally:
        await lab.close()


async def cmd_click(lab, a):
    client, _ = await lab.open()
    try:
        chat = ent(a.chat)
        msg = await client.get_messages(chat, ids=a.msg)
        if msg is None:
            raise LookupError(f"message {a.msg} not found in {a.chat}")
        data = bytes.fromhex(a.data) if a.data else find_callback_data(msg, text=a.text, index=a.index)
        peer = await client.get_input_entity(chat)
        ans = await client(functions.messages.GetBotCallbackAnswerRequest(peer=peer, msg_id=a.msg, data=data))
        # The bot usually edits the message it was pressed on; poll briefly so the output shows the effect.
        after = msg
        deadline = time.monotonic() + 2.0
        while time.monotonic() < deadline:
            await asyncio.sleep(0.4)
            fresh = await client.get_messages(chat, ids=a.msg)
            if fresh is None:
                break
            after = fresh
            if fresh.edit_date != msg.edit_date or fresh.text != msg.text:
                break
        answer = json.loads(dumps(ans)) if ans is not None else None
        return {
            "message": msg_view(msg),
            "callback": {"data_hex": data.hex(), "data_text": data.decode("utf-8", "replace")},
            "answer": answer,
            "answer_text": getattr(ans, "message", None),
            "message_after": msg_view(after),
        }
    finally:
        await lab.close()


async def cmd_press(lab, a):
    """Press a reply-keyboard button: Telethon sends the button text as a message."""
    client, _ = await lab.open()
    try:
        chat = ent(a.chat)
        recent = await client.get_messages(chat, limit=a.scan)
        target = next((m for m in recent if isinstance(m.reply_markup, types.ReplyKeyboardMarkup)), None)
        if target is None:
            raise LookupError(f"no reply keyboard in the last {a.scan} messages of {a.chat}")
        sent = await target.click(text=a.text)
        return {"keyboard_message": msg_view(target), "sent": msg_view(sent) if sent else None}
    finally:
        await lab.close()


async def cmd_edits(lab, a):
    client, _ = await lab.open()
    try:
        chat = ent(a.chat)
        seen = []
        ev = asyncio.Event()

        async def on_edit(event):
            if event.message.id == a.msg:
                seen.append(msg_view(event.message))
                lab.run.event("edit", message=msg_view(event.message))
                if len(seen) >= a.count:
                    ev.set()

        client.add_event_handler(on_edit, events.MessageEdited(chats=chat))
        try:
            await asyncio.wait_for(ev.wait(), a.timeout)
        except asyncio.TimeoutError:
            pass
        finally:
            client.remove_event_handler(on_edit)
        if len(seen) < a.count:
            raise TimeoutError(f"got {len(seen)}/{a.count} edits of message {a.msg} in {a.timeout}s")
        return {"edits": seen}
    finally:
        await lab.close()


async def cmd_dialogs(lab, a):
    client, _ = await lab.open()
    try:
        bot_id = None
        if a.bot:
            bot_id = (await client.get_input_entity(ent(a.bot))).user_id
        out = []
        async for d in client.iter_dialogs(limit=a.limit if not a.query else None):
            e = d.entity
            if a.query and a.query.lower() not in (d.name or "").lower():
                continue
            row = {"id": utils.get_peer_id(e), "title": d.name, "type": dialog_type(e),
                   "username": getattr(e, "username", None)}
            if bot_id and isinstance(e, types.Channel):
                try:
                    r = await client(functions.channels.GetParticipantRequest(e, bot_id))
                    row["bot_participant"] = type(r.participant).__name__
                except errors.UserNotParticipantError:
                    row["bot_participant"] = None
            out.append(row)
            if a.query and len(out) >= a.limit:
                break
        return {"dialogs": out}
    finally:
        await lab.close()


async def cmd_inline(lab, a):
    client, _ = await lab.open()
    try:
        chat = ent(a.chat) if a.chat else None
        res = await client.inline_query(ent(a.bot), a.query, entity=chat)
        rows = [{"index": i, "id": r.result.id, "type": r.result.type, "title": r.result.title,
                 "description": r.result.description} for i, r in enumerate(res)]
        data = {"results": rows}
        if a.click is not None:
            if not chat:
                raise ValueError("--click needs --chat")
            if not 0 <= a.click < len(res):
                raise LookupError(f"no result at index {a.click}; got {len(res)}")
            await asyncio.to_thread(lab.pace.wait)
            data["sent"] = msg_view(await res[a.click].click(chat))
        return data
    finally:
        await lab.close()


async def cmd_members(lab, a):
    client, _ = await lab.open()
    try:
        out = []
        async for u in client.iter_participants(ent(a.chat), limit=a.limit):
            p = getattr(u, "participant", None)
            out.append({"id": u.id, "username": u.username, "bot": bool(u.bot),
                        "role": type(p).__name__ if p else None})
        return {"members": out}
    finally:
        await lab.close()


async def cmd_promote(lab, a):
    names = [] if a.rights in ("none", "") else a.rights.split(",")
    bad = [n for n in names if n not in ADMIN_RIGHTS]
    if bad:
        raise ValueError(f"unknown rights {bad}; known: {', '.join(ADMIN_RIGHTS)}")
    client, _ = await lab.open()
    try:
        await client.edit_admin(ent(a.chat), ent(a.user), is_admin=bool(names), **{n: n in names for n in ADMIN_RIGHTS})
        return {"user": a.user, "rights": names}
    finally:
        await lab.close()


COMMANDS = {
    "doctor": cmd_doctor, "login-start": cmd_login_start, "login-finish": cmd_login_finish,
    "me": cmd_me, "send": cmd_send, "wait": cmd_wait, "list": cmd_list, "history": cmd_history,
    "click": cmd_click, "press": cmd_press, "edits": cmd_edits,
    "dialogs": cmd_dialogs, "inline": cmd_inline, "members": cmd_members, "promote": cmd_promote,
}


def build_parser():
    p = JsonParser(prog="tglab", description="Drive a Telegram user account; JSON-lines output.")
    p.add_argument("--min-interval", type=float, default=1.0, help="min seconds between send-type RPCs (cross-process)")
    p.add_argument("--max-flood-wait", type=int, default=60, help="sleep through FloodWait up to N seconds")
    p.add_argument("--flood-retries", type=int, default=2)
    sub = p.add_subparsers(dest="cmd", required=True, parser_class=JsonParser)

    sub.add_parser("doctor", help="check Telethon, credential presence and DC reachability (no login)")

    s = sub.add_parser("login-start", help="request a login code for a phone")
    s.add_argument("--phone", required=True)
    s = sub.add_parser("login-finish", help="submit the code (and optional 2FA password on stdin)")
    s.add_argument("--code", required=True)
    s.add_argument("--password-stdin", action="store_true")

    sub.add_parser("me", help="show the logged-in account")

    s = sub.add_parser("dialogs", help="chats the account sees, ids in Bot API form")
    s.add_argument("--limit", type=int, default=30)
    s.add_argument("--query", help="case-insensitive title filter")
    s.add_argument("--bot", help="also report whether this bot is a participant (channels and supergroups)")

    s = sub.add_parser("inline", help="run an inline query, optionally send one result")
    s.add_argument("--bot", required=True)
    s.add_argument("--query", required=True)
    s.add_argument("--chat")
    s.add_argument("--click", type=int, help="index of the result to send into --chat")

    s = sub.add_parser("members", help="participants of a chat")
    s.add_argument("--chat", required=True)
    s.add_argument("--limit", type=int, default=50)

    s = sub.add_parser("promote", help="set a user's admin rights in a chat ('none' demotes)")
    s.add_argument("--chat", required=True)
    s.add_argument("--user", required=True)
    s.add_argument("--rights", required=True, help="comma list of: " + ", ".join(ADMIN_RIGHTS))

    s = sub.add_parser("send", help="send text or a file")
    s.add_argument("--to", required=True)
    s.add_argument("--text")
    s.add_argument("--file")
    s.add_argument("--sticker", help=".webp or .tgs file, sent as a sticker")
    s.add_argument("--sticker-set", help="SHORTNAME[:INDEX], a sticker taken from an existing set")
    s.add_argument("--alt", default="🙂", help="emoji attached to --sticker")
    s.add_argument("--caption")
    s.add_argument("--as-document", action="store_true")
    s.add_argument("--reply-to", type=int)

    s = sub.add_parser("wait", help="block until new incoming message(s) after an id, or timeout")
    s.add_argument("--chat", required=True)
    s.add_argument("--after", type=int, required=True, help="only messages with id greater than this")
    s.add_argument("--timeout", type=float, default=30)
    s.add_argument("--count", type=int, default=1)
    s.add_argument("--from-id", type=int)
    s.add_argument("--poll", type=float, default=1.5)

    s = sub.add_parser("list", help="last N messages in a chat, newest first")
    s.add_argument("--chat", required=True)
    s.add_argument("--limit", type=int, default=10)

    s = sub.add_parser("history", help="dump a chat to JSONL with raw TL per message")
    s.add_argument("--chat", required=True)
    s.add_argument("--limit", type=int, default=200)
    s.add_argument("--out", required=True)

    s = sub.add_parser("click", help="press an inline button by label, row,col index, or callback data hex")
    s.add_argument("--chat", required=True)
    s.add_argument("--msg", type=int, required=True)
    g = s.add_mutually_exclusive_group(required=True)
    g.add_argument("--text")
    g.add_argument("--index", help="row,col")
    g.add_argument("--data", help="callback data as hex")

    s = sub.add_parser("press", help="press a reply-keyboard button (sends its text)")
    s.add_argument("--chat", required=True)
    s.add_argument("--text", required=True)
    s.add_argument("--scan", type=int, default=20, help="how far back to look for the keyboard")

    s = sub.add_parser("edits", help="wait for edits of one message")
    s.add_argument("--chat", required=True)
    s.add_argument("--msg", type=int, required=True)
    s.add_argument("--timeout", type=float, default=30)
    s.add_argument("--count", type=int, default=1)
    return p


def main(argv=None):
    p = build_parser()
    a = p.parse_args(argv)
    try:
        run = Run(a.cmd)
    except ValueError as e:
        print(dumps({"ok": False, "cmd": a.cmd, "error": {"type": "usage", "message": str(e)}}))
        return EXIT["usage"]
    lab = Lab(run, a)
    fn = COMMANDS[a.cmd]
    try:
        data = asyncio.run(fn(lab, a))
        run.finish(True, cmd_data=data)
        return EXIT["ok"]
    except NotAuthorized as e:
        return fail(run, "not_authorized", str(e), EXIT["not_authorized"])
    except Credentials as e:
        return fail(run, "credentials", str(e), EXIT["credentials"])
    except errors.FloodWaitError as e:
        return fail(run, "flood_wait", str(e), EXIT["limit"], retry_after=e.seconds)
    except (errors.PeerFloodError, errors.SlowModeWaitError) as e:
        return fail(run, type(e).__name__, str(e), EXIT["limit"], retry_after=getattr(e, "seconds", None))
    except (errors.ApiIdInvalidError, errors.ApiIdPublishedFloodError) as e:
        return fail(run, "credentials", str(e), EXIT["credentials"])
    except TimeoutError as e:
        return fail(run, "timeout", str(e), EXIT["timeout"])
    except (LookupError, ValueError) as e:
        return fail(run, "bad_input", str(e), EXIT["error"])
    # Before the RPCError clause: these are UnauthorizedError, hence RPCError subclasses, and
    # Python takes the first matching clause.
    except (errors.AuthKeyUnregisteredError, errors.SessionRevokedError, errors.SessionExpiredError,
            errors.UserDeactivatedError, errors.UserDeactivatedBanError) as e:
        return fail(run, "not_authorized", f"session no longer valid ({type(e).__name__}); run lab/bin/doctor; the human must log in again", EXIT["not_authorized"])
    except errors.RPCError as e:
        return fail(run, "rpc_error", str(e), EXIT["error"], rpc_code=getattr(e, "code", None))
    except Exception as e:  # keep stdout JSON even for unexpected failures
        return fail(run, type(e).__name__, str(e), EXIT["error"])


if __name__ == "__main__":
    sys.exit(main())
