# Lab setup (for humans)

The lab lets an agent check ExGram against real Telegram instead of guessing. Three layers, each there for a reason:

| layer | acts as | why |
|---|---|---|
| `lab/bin/lab call` / `bot` (Elixir) | the test bot | the real ExGram code under test, with evidence per request |
| secretary bot (`lab/bin/lab say` / `wait`) | the owner, through Chat Automation | lets a script talk to the test bot as a user, no human typing |
| `lab/tglab/tglab` (Telethon) | the owner's user account | a bot cannot press another bot's inline buttons, nor see user-side message ids; a user can |

Commands are in [README.md](README.md) and [tglab/README.md](tglab/README.md). Agents follow [the skill](../.agents/skills/ex-gram-lab/SKILL.md).

## Prerequisites

Python 3 with venv, Elixir, a Telegram account you own, a phone to receive login codes.

## Steps

1. **Two bots** in @BotFather: the test bot (the one under test) and the secretary. Use a dedicated pair.
2. **Secretary bot** in the BotFather mini app: turn on *Secretary Mode* and, under *Mode Settings*, *Bot-to-Bot Communication Mode*. Without the second one the secretary's messages never reach the test bot.
3. **api_id / api_hash** at https://my.telegram.org > API development tools.
4. **Root `.env`** (gitignored):

       TEST_BOT_TOKEN=...
       TEST_SECRETARY_BOT_TOKEN=...
       TEST_API_ID=...
       TEST_API_HASH=...
       # optional: chats where the test bot is an administrator
       TEST_GROUP_ID=-100...
       TEST_CHANNEL_ID=-100...

5. **Chat Automation**: Telegram > Settings > Chat Automation > pick the secretary bot, restrict it to the chat with the test bot (open that chat first and send `/start`), allow it to reply to messages.
6. **Telethon login**, typed by you in a terminal. Never paste the code or the 2FA password into an agent chat (use a private secret channel if an agent must do it):

       lab/tglab/tglab login-start --phone +<number>
       lab/tglab/tglab login-finish --code <code>
       printf '%s' "$PASSWORD" | lab/tglab/tglab login-finish --code <code> --password-stdin   # only with 2FA

   The login account must be the same account that did step 5.
7. **Optional group and channel**: create a supergroup and a channel (the scenarios expect the title "ExGram Tests" for both) and add the test bot as administrator: the group needs change info, delete messages, invite users, pin messages; the channel needs post, edit and delete messages and change info. `lab/tglab/tglab promote --chat <id> --user @TESTBOT --rights change_info,delete_messages,invite_users,pin_messages` does it as the owner. Find the ids with `lab/tglab/tglab dialogs --query "ExGram Tests"` (supergroup and channel ids look like `-100...`) and put them in `TEST_GROUP_ID` and `TEST_CHANNEL_ID`. Leave group privacy mode on (the BotFather default): the group scenario tests it. For `chosen_inline_result` set Inline feedback to 100% in BotFather.
8. **Check everything**: `lab/bin/doctor`. Add `--probe` once to verify Bot-to-Bot mode with a real round trip (it starts a tiny echo bot as the test bot and sends one message). Exit code 0 means every required check passed; each failure says what is wrong, the fix, and `fix_by` (`human` or `agent`).

## Install the agent skill

The skill is `.agents/skills/ex-gram-lab/SKILL.md`, in the repo, so agents that read `.agents/skills/` find it
without any step. For others:

- Claude Code: `mkdir -p .claude/skills && ln -s ../../.agents/skills/ex-gram-lab .claude/skills/ex-gram-lab`
- Any agent with a user-level skills directory: copy or symlink the `ex-gram-lab` directory into it.

The skill tells the agent to run `lab/bin/doctor` first and to stop and ask you when a fix needs a human.

## Safety

- Use a dedicated bot pair, never a production bot. `doctor` and `drain` discard pending updates of both bots and reset the test bot's update subscription.
- The secretary acts with the owner's rights inside the chats Chat Automation allows. Keep it restricted to the test bot chat.
- The Telethon session is the account: whoever holds `lab/tglab/.state/session.session` (or `TEST_SESSION`) is you. Keep it mode 600, never copy it.
- Keep volume low: tglab paces sends (1 s default) and stops on FloodWait. Do not loop.
- Never run with `debug: true`: ExGram would log request bodies, tokens included.
- Gitignored: `.env`, `lab/.state/` (business connection cache, builds, master worktree), `lab/tglab/.state/` (venv, session), `lab/runs/` (evidence).
- `LAB_ENV_FILE` points the lab at another env file, `LAB_STATE_DIR` at another tglab session directory; useful to test the doctor itself.
