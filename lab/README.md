# lab

Agent-operated lab: drive ExGram against real Telegram from a shell and collect evidence.
It is a separate mix project (path dependency on the library), outside the library package and its CI.

Setup for humans is in [SETUP.md](SETUP.md), the agent playbook in [the skill](../.agents/skills/ex-gram-lab/SKILL.md). Run `lab/bin/doctor`
before anything else. Credentials come from the root `.env` (or the file named by `LAB_ENV_FILE`); secret values
are redacted from every output and evidence file.

    lab/bin/lab [--lib master|<path>] <command>

`--lib master` uses a detached worktree of master under `lab/.state/lib-master`; each target has its own
build and deps under `lab/.state/<target>`. No `--lib` means the checkout this lab lives in.

Commands (each prints one JSON object: `ok`, `data` or `error`, `evidence`, `lib`):

- `doctor [--probe]`: Elixir-side preflight; `lab/bin/doctor` runs it together with the Telethon checks
- `methods [substring]`: API functions and their positional argument count
- `call <test|secretary> <function> [json_args_list] [json_opts_map]`: `{"_model": "InlineKeyboardMarkup", ...}`
  in args or opts builds the `ExGram.Model` struct
- `say <text>`: send as the owner to the test bot (through the secretary's business connection)
- `wait [seconds]`: next business_message from the test bot
- `drain`: drop pending updates on both bots
- `run <script.exs>`: run a script with `Lab` imported (see `examples/`)
- `bot <file.ex> <Module> [--for seconds] [--allowed a,b,c]`: run a bot module with polling as the test bot
  (default 60s); `--allowed` sets `allowed_updates` (needed for `my_chat_member`, `chat_member`, `channel_post`)

Errors are `{"ok": false, "error": {"type", "message", "fix"?}}`; a missing or rejected token points at `lab/bin/doctor`.

Run `bot` in the background, then `say` and `wait` from another shell. Evidence lands in
`lab/runs/<run_id>/events.jsonl` and `summary.txt`.

The business connection id is cached in `lab/.state/business_connection_id` the first time a
business_connection or business_message update passes through the secretary's updates.

Environment: `LAB_ENV_FILE` (env file instead of the root `.env`, honoured by `lab` and `tglab`),
`LAB_STATE_DIR` (tglab session directory).

## Scenarios

`examples/*.py` are drivers: each starts a bot module from `examples/*_bot.ex`, acts as the owner through tglab,
checks the result on the user side and in the evidence, prints `PASS`/`FAIL`/`SKIP` lines and one final JSON summary
(exit 1 on any failure). Run the same driver with `--lib master` and without, then compare.

    python3 lab/examples/<area>.py [--lib master|<path>]

| driver | bot | covers |
|---|---|---|
| `inline.py` | `inline_bot.ex` | inline queries: article and photo results, `answer_inline_query` options (cache_time, is_personal, button, next_offset), clicking a result, a callback on an inline-sent message, `chosen_inline_result` (needs Inline feedback at 100% in BotFather, otherwise it is reported as SKIP) |
| `group.py` | `group_bot.ex` | `TEST_GROUP_ID`: privacy mode (the bot is demoted to member, then promoted back), `/cmd` and `/cmd@bot`, replies, mentions, `my_chat_member`, callbacks, edit, delete, pin, unpin, title and description round trips, `get_chat`, `get_chat_member`, member count, administrators |
| `channel.py` | `channel_bot.ex` | `TEST_CHANNEL_ID`: post text and photo, edit, delete, `channel_post` updates, `get_chat`, forward and copy between the private chat and the channel; every message it creates is deleted |
| `stickers.py` | `sticker_bot.ex` | receive a sticker, resend by file_id, upload `{:file, ..}` and `{:file_content, ..}`, `get_sticker_set`, and the lifecycle of a throwaway set (`create_new_sticker_set`, `add_sticker_to_set`, `set_sticker_position_in_set`, `set_sticker_set_title`, `delete_sticker_from_set`, `delete_sticker_set`), deleted in every outcome |

`harness.py` has the shared helpers and `stickergen.py` makes the sticker images (standard library only). The group
driver changes the title, description and pins of the lab group and restores them; the bot's admin rights are
restored to the ones listed in `group.py`. Do not run two drivers at once: they share the one poller and the chats.
