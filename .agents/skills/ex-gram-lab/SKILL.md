---
name: ex-gram-lab
description: Verify ExGram behaviour against real Telegram with the lab under lab/ (real bot, a user account driven by Telethon, optional business path). Use when a task needs evidence from the live Bot API or a real client, such as checking a method, a bot flow, inline buttons, edits, media, or comparing a branch with master.
---

# ex-gram-lab

Human setup: [SETUP.md](../../../lab/SETUP.md). Command details: [README.md](../../../lab/README.md), [tglab/README.md](../../../lab/tglab/README.md). Run all commands from the repo root.

## When to use it

Use `ExGram.Test` and unit tests for logic, dispatch and request shapes: they are fast and deterministic. Use the lab only to confirm what Telegram really does: accepted parameters, real update shapes, ids, button flows, edits, media, behaviour differences between branches. A lab pass never replaces a unit test.

## Always run the doctor first

    lab/bin/doctor            # add --probe once per session to prove the secretary round trip

One JSON object; exit 0 means every required check passed. For each failed check read `problem`, `fix`, `fix_by`.

- `fix_by: agent`: do it yourself (stop a leftover `lab/bin/lab bot`, remove a webhook with `lab/bin/lab call test delete_webhook`, rerun after a network error).
- `fix_by: human`: stop and ask the user, quoting `fix`. Needed for BotFather settings, bot tokens, Chat Automation, Telethon login, group and channel setup.
- Never ask for tokens, api_hash, login codes or 2FA passwords in chat. The human edits `.env` or types them in a terminal. Never print or read `.env` or `lab/tglab/.state`.
- `same_account` failing is serious: the user side and the secretary are different people, results are meaningless until fixed.
- Optional failures (`TEST_GROUP_ID`, `TEST_CHANNEL_ID`, probe) only block work that needs them. `test_group_id` and `test_channel_id` pass when the id is a supergroup/group (resp. channel) and the bot is an administrator there; they list the bot's `can_*` rights. Find the ids with `lab/tglab/tglab dialogs --query <title>`; the admin rights can be set with `tglab promote`. If doctor itself cannot run, fix `lab_layer` (mix deps or compile) first.

Other commands fail with `{"ok": false, "error": {"type", "message", "fix"}}` and point back to the doctor on missing or rejected tokens and missing sessions.

## Commands

    lab/bin/lab [--lib master|<path>] methods|call|say|wait|drain|run|bot|doctor
    lab/tglab/tglab doctor|me|send|wait|list|history|click|press|edits|dialogs|inline|members|promote
    python3 lab/examples/inline|group|channel|stickers.py [--lib master]   # scenario drivers, PASS/FAIL lines + JSON

Evidence of a run: `lab/runs/<run_id>/` with `events.jsonl` (every request, update and note, redacted), `summary.txt`, and `tglab.jsonl` (user-side steps). Share one directory with `TGLAB_RUN=<run_id>`. Cite these paths in the report.

## Recipes

**One API method**

    lab/bin/lab methods send_
    lab/bin/lab call test send_message '[CHAT_ID, "hi"]' '{"parse_mode": "HTML"}'

Models: `{"_model": "InlineKeyboardMarkup", "inline_keyboard": [[{"_model": "InlineKeyboardButton", "text": "a", "callback_data": "a"}]]}`.

**Run a bot and drive it as the user**

    lab/bin/lab bot lab/examples/button_bot.ex ButtonBot --for 90 &   # polls as the test bot; one poller only
    out=$(lab/tglab/tglab send --to @TESTBOT --text /start)           # id of the sent message in data.sent.id
    lab/tglab/tglab wait --chat @TESTBOT --after <sent id> --timeout 20
    lab/tglab/tglab list --chat @TESTBOT --limit 5                    # user-side ids of the bot's messages
    lab/tglab/tglab click --chat @TESTBOT --msg <id from list> --text "Next"
    lab/tglab/tglab edits --chat @TESTBOT --msg <id> --timeout 15
    lab/tglab/tglab press --chat @TESTBOT --text "Share"              # reply keyboard

**Groups, channels, inline mode, stickers**: use the drivers in `lab/examples/` (list in [README.md](../../../lab/README.md#scenarios)); copy one as the starting point for a new scenario. Useful single commands:

    lab/tglab/tglab dialogs --query "ExGram" --bot @TESTBOT           # ids and the bot's role
    lab/tglab/tglab send --to -100GROUPID --text "/ping"               # as the owner, in a group or channel
    lab/tglab/tglab inline --bot @TESTBOT --query articles --chat @TESTBOT --click 0
    lab/tglab/tglab send --to @TESTBOT --sticker-set AnimatedEmojies:0
    lab/bin/lab bot lab/examples/group_bot.ex GroupBot --for 120 --allowed message,my_chat_member,chat_member

Write the bot as a module in a file (see `lab/examples/`), outside the library tree. The secretary path (`lab/bin/lab say` then `wait`) is optional: use it only when a script must act without tglab.

**Multi-step script**: write `lab/examples/<name>.exs` using `say`, `wait_reply`, `note`, `as(:test)`, `drain` (see `start_roundtrip.exs`, `get_me.exs`) and run `lab/bin/lab run lab/examples/<name>.exs`. `note/1` puts your observations in the evidence.

**Branch against master**: run the same recipe twice, `lab/bin/lab --lib master ...` and `lab/bin/lab ...` (or `--lib <path>`), then compare the two `events.jsonl`. The `lib` field of every output names the commit.

## Traps

- In a group the bot sees plain text only if it is an administrator (or privacy mode is off). Demote it with `tglab promote --rights none` to test privacy mode and promote it back.
- Only the bot can be added to the lab group and channel: join, leave and `chat_member` updates of other users cannot be produced (no second account).
- `chosen_inline_result` needs Inline feedback in BotFather; ExGram dispatches it, like `channel_post` and `my_chat_member`, as `{:update, %Update{}}`. `/cmd@bot` needs `middleware(ExGram.Middleware.IgnoreUsername)`.
- Inline query result structs need `type:` set explicitly; `InputSticker` with a nested upload tuple may not encode, upload with `upload_sticker_file` first.
- A bot that crashes the evidence handler (raw bytes in a request) stops logging: the lab now writes `<N bytes>` for non-UTF-8 binaries.
- Kill leftover pollers before a run: `lab/bin/lab bot` processes keep polling for their `--for` time, and a second poller splits the updates.

- Bot API message ids differ from user-side ids. Get ids to click from `tglab list`, not from `send_message` results.
- Telegram remembers `allowed_updates` per bot. Doctor and `drain` reset the test bot to the default; do the same before a run if you restricted it.
- ExGram dispatches captioned media as `{:text, caption, msg}`. Match `document`/`photo` clauses before the text clause, or inspect the caption.
- A bot cannot press another bot's buttons; only `tglab click` can.
- A polling bot needs a single poller: a 409 means another process polls or a webhook is set.
- Respect FloodWait: tglab paces and reports `retry_after`; wait it out, do not retry in a loop.
- Never run destructive methods: `log_out`, `close`, `delete_webhook` on bots other than the test pair, anything that changes the owner's real chats (deleting, banning, leaving, editing chats other than the lab group and channel).
- Never enable `debug: true` in a bot module.

## Final report

State: what was run (exact commands), evidence paths (`lab/runs/<run_id>/`), pass or fail per behaviour with the observed fact (message text, callback answer, edit, error), the library commit (`lib` field), doctor status including skipped optional checks, and an explicit list of what was not validated.
