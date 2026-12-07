# tglab

Drives the owner's Telegram user account from a shell. It exists because a bot
cannot press another bot's inline buttons; a user account can. Every call prints one
JSON object and appends its steps to `lab/runs/<run_id>/tglab.jsonl`.

    tglab/tglab <command> [options]

The wrapper creates a venv under `lab/tglab/.state/venv` on first use and installs
`requirements.txt` (`telethon==1.46.0`). Set `TGLAB_RUN=<id>` to share one
`lab/runs/<id>/` directory with the Elixir layer; otherwise an id is generated.

## Credentials

`TEST_API_ID` and `TEST_API_HASH` come from the root `.env` or the environment. The
session is either `TEST_SESSION` (a Telethon string session) or the file
`lab/tglab/.state/session.session` (mode 600, gitignored). Nothing secret is printed:
personal fields are redacted in evidence and known secret values are scrubbed from
every output line.

## Login (once, done by the owner)

    tglab/tglab login-start --phone +<number>     # the code arrives in the Telegram app
    tglab/tglab login-finish --code <code>
    printf '%s' "$PASSWORD" | tglab/tglab login-finish --code <code> --password-stdin   # if 2FA is on

`login-start` keeps the code hash in `.state/login.json`; `login-finish` deletes it.
Check with `tglab/tglab me`.

## Commands

| command | purpose |
|---|---|
| `doctor` | Telethon version, credential presence, DC reachability (no login needed) |
| `login-start`, `login-finish` | see above |
| `me` | the logged-in account |
| `send --to X (--text T \| --file F [--caption C] \| --sticker F.webp\|F.tgs [--alt EMOJI] \| --sticker-set NAME[:INDEX]) [--reply-to ID]` | send a message; `X` is `@name` or a numeric id, `-100...` for groups and channels |
| `dialogs [--limit N] [--query TEXT] [--bot @name]` | chats the account sees: id (Bot API form), title, type, username; `--bot` adds that bot's participant role in channels and supergroups |
| `inline --bot @name --query TEXT [--chat X] [--click INDEX]` | run an inline query and list the results; `--click` sends that result into `--chat` and prints the message |
| `members --chat X [--limit N]` | participants with their role |
| `promote --chat X --user @name --rights a,b,...` | set admin rights (`none` demotes); rights: change_info, post_messages, edit_messages, delete_messages, ban_users, invite_users, pin_messages, add_admins, manage_call, anonymous |
| `wait --chat X --after ID [--timeout S] [--count N] [--from-id ID]` | block for new incoming messages |
| `list --chat X [--limit N]` | last messages, newest first |
| `history --chat X --out FILE [--limit N]` | dump raw TL plus a view per message as JSONL |
| `click --chat X --msg ID (--text LABEL \| --index ROW,COL \| --data HEX)` | press an inline button |
| `press --chat X --text LABEL` | press a reply-keyboard button (sends its text) |
| `edits --chat X --msg ID [--timeout S] [--count N]` | wait for edits of one message |

Global options (before the command): `--min-interval` (default 1.0 s between sends,
enforced across processes by a flock on `.state/pace.lock`), `--max-flood-wait`,
`--flood-retries`.

Exit codes: 0 ok, 1 error, 2 usage, 3 not authorized, 4 timeout, 5 flood or peer limit,
6 missing API credentials. Errors carry `error.type` and `error.message`.

## Examples against @<your test bot>

    # send, remember the id, wait for the bot's reply
    out=$(tglab/tglab send --to @<your test bot> --text /start)
    id=$(printf '%s' "$out" | python3 -c 'import json,sys;print(json.load(sys.stdin)["data"]["sent"]["id"])')
    tglab/tglab wait --chat @<your test bot> --after "$id" --timeout 20

    # press an inline button by label (or --index 0,1, or --data <hex>) on message 42
    tglab/tglab click --chat @<your test bot> --msg 42 --text "Next"

`click` reports `callback.data_text` (the callback_data pressed), `answer_text` (the
callback answer shown to the user), and `message` versus `message_after`, the message
before and shortly after the press, so an edit by the bot is visible.

    # press a reply-keyboard button
    tglab/tglab press --chat @<your test bot> --text "Share"

    # watch a message being edited
    tglab/tglab edits --chat @<your test bot> --msg 42 --timeout 15

`send --sticker` uploads the file as a sticker document (`image/webp` or `application/x-tgsticker`,
sticker attribute, 512x512). Telegram does not turn such an upload into a real sticker: the Bot API shows
it to a bot as `document`. Use `--sticker-set` to send a sticker that belongs to a set (the Bot API then
reports `sticker`). `dialogs` lists the ids to put in `TEST_GROUP_ID` and `TEST_CHANNEL_ID`.

## Self check

    lab/tglab/.state/venv/bin/python lab/tglab/selfcheck.py

Offline: FloodWait retry and give-up, send pacing, redaction, TL serialization and the
no-session exit code.
