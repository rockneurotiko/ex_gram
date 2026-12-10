# Getting Started

This guide walks you through creating your first ExGram bot from scratch.

## Prerequisites

Make sure you have:
- Elixir installed (1.15 or later)
- A Telegram Bot Token from [@BotFather](https://t.me/botfather)
- Completed the [Installation](installation.md) guide

## Create a New Project

Create a new Elixir project with supervision tree:

```bash
mix new my_bot --sup
cd my_bot
```

## Install ExGram

Add ExGram to `mix.exs` as shown in the [Installation](installation.md) guide, then:

```bash
mix deps.get
```

## Add formatter (Optional)

It is recommended to add `ExGram` to your `.formatter.exs` deps, that way the DSL will look clean.

```elixir
# .formatter.exs
[
    # ....
    import_deps: [:ex_gram] # Add :ex_gram here
]
```

## Generate Your Bot

ExGram provides a Mix task to generate a bot module:

```bash
mix bot.new
```

This creates `lib/my_bot/bot.ex` with a basic bot structure:

```elixir
defmodule MyBot.Bot do
  @bot :my_bot

  use ExGram.Bot,
    name: @bot,
    setup_commands: true

  command("start")
  command("help", description: "Print the bot's help")

  middleware(ExGram.Middleware.IgnoreUsername)

  def handle({:command, :start, _msg}, context) do
    answer(context, "Hi!")
  end

  def handle({:command, :help, _msg}, context) do
    answer(context, "Here is your help:")
  end
end
```

### Understanding the Generated Bot

- `@bot :my_bot` - Internal name for your bot
- `use ExGram.Bot` - Imports the bot framework
- `setup_commands: true` - Automatically registers commands with Telegram
- `command/1-2` - Declares commands that your bot handles
- `middleware/1` - Adds middleware to the processing pipeline (see `ExGram.Middleware`)
- `handle/2` - Handles incoming updates (callback from `c:ExGram.Handler.handle/2`)

## Configure Your Application

Get your bot token from [@BotFather](https://t.me/botfather). The bot takes it from the
`token:` option of the bot if it has one, then from `config :ex_gram, token: ...`. Only a
non-blank string counts as a token, so `nil`, `""` and a whitespace-only string are
absent, and an absent `token:` option falls through to the configured token. When
neither place has a token the supervisor refuses to start and returns an
`ExGram.Error` naming both.

The `token:` option is what [Multiple Bots](multiple-bots.md) uses to give each bot its own
token. A single bot reads the application key, which is set in two places: one for
development, one for production. Both take the token from `BOT_TOKEN`, so the variable has to
be present wherever the project runs, `test` and CI included: the supervision tree starts the
bot there as well. Give the bot `method: :test` there, with any non-blank value in
`BOT_TOKEN`, so a test run does not poll Telegram; [Testing](testing.md) has the setup.

### Development

A project made with `mix new --sup` has no `config` directory yet: create the file with
`import Config` at the top, and read the token from the environment there.

```elixir
# config/config.exs
import Config

config :ex_gram, token: {:system, "BOT_TOKEN"}
```

The value is read from the environment at runtime, so the file holds the name of the variable
and nothing else. It is committed as written: there is no secret in it. Export the token in
the shell you start the bot from.

```bash
export BOT_TOKEN="123456:your-development-token"
```

### Production

`config/runtime.exs` runs at boot, before the application starts, in development and in a
release alike. It sets the same `:ex_gram, :token` key and overrides what the compiled
config holds, and it reads the variable eagerly, so a missing token stops the boot and names
the variable, instead of surfacing later at the first call.

```elixir
# config/runtime.exs
import Config

config :ex_gram, token: System.fetch_env!("BOT_TOKEN")
```

Give the release `BOT_TOKEN` through whatever your platform offers: a secret, an env file,
a service unit.

`runtime.exs` is evaluated in every environment, `test` included, so it raises before a
single test runs when `BOT_TOKEN` is unset.

## Add Bot to Supervision Tree

Open `lib/my_bot/application.ex` and add ExGram and your bot to the children list:

```elixir
defmodule MyBot.Application do
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      ExGram,
      {MyBot.Bot, [method: :polling]}
    ]

    opts = [strategy: :one_for_one, name: MyBot.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
```

**Key points:**
- `ExGram` must be started before your bot
- `method: :polling` - Use polling to receive updates, learn more about how to get updates [in this guide](polling-and-webhooks.md)
- no `token:` here - the bot reads the application key configured above

## Run Your Bot

Start your bot, in the shell where you exported `BOT_TOKEN`:

```bash
mix run --no-halt
```

Open Telegram and send `/start` to your bot. It should reply with "Hi!"

## Next Steps

Now that you have a working bot:

- [Handling Updates](handling-updates.md) - Learn about different update types
- [Sending Messages](sending-messages.md) - Explore the DSL for building responses
- [Polling and Webhooks](polling-and-webhooks.md) - Configure how your bot receives updates
- [Multiple Bots](multiple-bots.md) - Run several bots in one application, each with its own token

## Troubleshooting

### "No bot token was found"

The supervisor started without a token. Export `BOT_TOKEN` in the shell that starts the
process, which is what both configurations read, or pass `token:` in the supervision tree for
that bot, as shown in [Multiple Bots](multiple-bots.md). The error message names both places
the bot looks.

### Bot doesn't respond

1. Verify your token is correct
2. Check logs for errors: `Logger.configure(level: :debug)`

### "Registry.ExGram not started"

Make sure `ExGram` is in your supervision tree before your bot.
