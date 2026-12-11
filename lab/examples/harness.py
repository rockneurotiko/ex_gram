"""Shared driver helpers for the scenario scripts (stdlib only).

A driver starts a bot module with `lab/bin/lab bot` in the background, acts as the owner through
tglab, and checks what the bot did from the evidence file (`events.jsonl`: every request and
update the bot saw) and from what the user side sees. Each check prints PASS/FAIL; `finish`
prints one JSON summary and exits 1 if anything failed.
"""
import argparse
import atexit
import glob
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[2]
LAB = ROOT / "lab"


def _json(argv, **kw):
    out = subprocess.run(argv, capture_output=True, text=True, cwd=ROOT, **kw).stdout
    try:
        return json.loads(out)["data"]
    except (ValueError, KeyError, TypeError):
        raise SystemExit(json.dumps({"ok": False, "error": f"{argv[0]} {argv[1]} failed, run lab/bin/doctor"}))


# The test bot and the logged-in account come from the credentials, never from this file.
_bot = _json([str(LAB / "bin" / "lab"), "call", "test", "get_me"])
BOT = "@" + _bot["username"]
BOT_ID = _bot["id"]
OWNER_ID = _json([str(LAB / "tglab" / "tglab"), "me"])["id"]
OTHER_BOT = "@" + _json([str(LAB / "bin" / "lab"), "call", "secretary", "get_me"])["username"]  # a second bot, to address in groups
os.environ["LAB_BOT_USERNAME"] = _bot["username"]
os.environ["LAB_OWNER_ID"] = str(OWNER_ID)


def env_id(name):
    """Chat ids live in the env file in use (LAB_ENV_FILE, else the root .env); ids are not secrets."""
    path = ROOT / (os.environ.get("LAB_ENV_FILE") or ".env")
    for line in path.read_text().splitlines():
        if line.startswith(name + "="):
            return int(line.split("=", 1)[1].strip().strip('"').strip("'"))
    raise SystemExit(json.dumps({"ok": False, "error": f"{name} missing from {path}"}))


class Scenario:
    def __init__(self, area):
        p = argparse.ArgumentParser()
        p.add_argument("--lib", default="default", help="master, default or a path")
        self.args = p.parse_args()
        self.area = area
        self.target = "default" if self.args.lib == "default" else self.args.lib
        self.results = []
        self.proc = None
        self.out = None
        self.out_path = None
        self.run_dir = None
        self.tg_env = dict(os.environ)

    # ---- bot process ----
    def start_bot(self, file, module, secs=240, allowed=None):
        drained = subprocess.run([str(LAB / "bin" / "lab"), "drain"], capture_output=True, text=True, cwd=ROOT)
        if drained.returncode != 0:
            detail = drained.stdout.strip() or drained.stderr.strip()
            raise SystemExit(json.dumps({"ok": False, "error": f"drain failed ({drained.returncode}): {detail}"}))
        before = set(glob.glob(str(LAB / "runs" / "*")))
        cmd = [str(LAB / "bin" / "lab")]
        if self.args.lib != "default":
            cmd += ["--lib", self.args.lib]
        cmd += ["bot", str(LAB / "examples" / file), module, "--for", str(secs)]
        if allowed:
            cmd += ["--allowed", ",".join(allowed)]
        # mkstemp: the name is unpredictable and the file already exists 0600, so a symlink
        # planted in /tmp cannot be followed. A killed poller dumps its state, token included.
        fd, self.out_path = tempfile.mkstemp(prefix=f"lab-{self.area}-", suffix=".out")
        self.out = os.fdopen(fd, "w")  # fdopen's .name is the fd number, the path is kept above
        self.proc = subprocess.Popen(cmd, stdout=self.out, stderr=subprocess.STDOUT, cwd=ROOT)
        atexit.register(self._stop)  # never leave a poller behind
        for _ in range(240):
            time.sleep(1)
            new = [d for d in glob.glob(str(LAB / "runs" / "*")) if d not in before]
            for d in new:
                f = pathlib.Path(d) / "events.jsonl"
                if f.exists() and '"starting' in f.read_text() and self.proc.poll() is None:
                    self.run_dir = pathlib.Path(d)
                    self.tg_env["TGLAB_RUN"] = self.run_dir.name
                    time.sleep(2)  # first long poll in flight
                    return
            if self.proc.poll() is not None:
                break
        raise SystemExit(json.dumps({"ok": False, "error": "bot did not start", "log": self.out_path}))

    def stop_bot(self):
        self._stop()
        if self.out_path and os.path.exists(self.out_path):
            os.unlink(self.out_path)

    def _stop(self):
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(10)
            except subprocess.TimeoutExpired:
                self.proc.kill()

    # ---- user side ----
    def tg(self, *argv):
        r = subprocess.run([str(LAB / "tglab" / "tglab"), *argv], capture_output=True, text=True, env=self.tg_env)
        try:
            return json.loads(r.stdout.strip().splitlines()[-1])
        except (IndexError, ValueError):
            return {"ok": False, "error": {"type": "no_output", "message": r.stderr[-300:]}}

    def send(self, to, text, **kw):
        a = ["send", "--to", str(to), "--text", text]
        for k, v in kw.items():
            a += [f"--{k.replace('_', '-')}", str(v)]
        r = self.tg(*a)
        return r["data"]["sent"]["id"] if r["ok"] else None

    def wait(self, chat, after, timeout=15, count=1):
        r = self.tg("wait", "--chat", str(chat), "--after", str(after), "--timeout", str(timeout),
                    "--count", str(count))
        return r["data"]["messages"] if r["ok"] else []

    def latest(self, chat, limit=8):
        r = self.tg("list", "--chat", str(chat), "--limit", str(limit))
        return r["data"]["messages"] if r["ok"] else []

    # ---- evidence ----
    def events(self, kind=None):
        out = []
        for line in (self.run_dir / "events.jsonl").read_text().splitlines():
            e = json.loads(line)
            if kind is None or e.get("kind") == kind:
                out.append(e)
        return out

    def updates(self, key):
        return [e["update"] for e in self.events("update") if key in e["update"]]

    def requests(self, method, actor="bot"):
        return [e for e in self.events("request") if e["method"] == method and e.get("actor") == actor]

    def until(self, fn, timeout=15):
        end = time.time() + timeout
        while time.time() < end:
            v = fn()
            if v:
                return v
            time.sleep(1)
        return fn()

    # ---- results ----
    def check(self, name, ok, detail=""):
        ok = bool(ok)
        self.results.append({"name": name, "ok": ok, "detail": str(detail)[:300] if not ok else ""})
        print(f"{'PASS' if ok else 'FAIL'} {name}" + (f": {str(detail)[:300]}" if detail and not ok else ""), flush=True)
        return ok

    def note(self, text):
        self.results.append({"name": "note", "ok": True, "note": text, "detail": ""})
        print(f"NOTE {text}", flush=True)

    def skip(self, name, why):
        self.results.append({"name": name, "ok": True, "skipped": why, "detail": ""})
        print(f"SKIP {name}: {why}", flush=True)

    def finish(self):
        self.stop_bot()
        if sys.exc_info()[0]:  # called from a finally while the driver crashed
            import traceback
            traceback.print_exc()
            self.check("driver ran to the end", False, sys.exc_info()[1])
        failed = [r["name"] for r in self.results if not r["ok"]]
        notes = [r["note"] for r in self.results if r["name"] == "note"]
        skipped = [r["name"] for r in self.results if r.get("skipped")]
        print(json.dumps({"area": self.area, "skipped": skipped, "target": self.target, "ok": not failed,
                          "passed": sum(1 for r in self.results if r["ok"] and r["name"] != "note" and not r.get("skipped")),
                          "failed": failed, "notes": notes,
                          "evidence": str(self.run_dir), "checks": len(self.results) - len(notes)}))
        sys.exit(1 if failed else 0)
