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

Get your bot token from [@BotFather](https://t.me/botfather). The bot looks for it in the
`token:` option of the bot first, then in the `:ex_gram, :token` application config. Only a
non-empty string counts, so `nil` and `""` are treated as missing. When neither place has a
token the supervisor refuses to start and returns an `ExGram.Error` that names both places.

There are two ways to set it: one for development, one for production.

### Development

The key the bot reads lives in `config/config.exs`. A project made with `mix new --sup` has
no `config` directory yet: create the file with `import Config` at the top.

```elixir
# config/config.exs
import Config

config :ex_gram, token: "YOUR_BOT_TOKEN_HERE"
```

That file is committed and its value is compiled into every release, so what you write there
stays a placeholder. The real token reaches the bot from the environment when it boots.

### Production

`config/runtime.exs` runs at boot, before the application starts, in development and in a
release alike:

```elixir
# config/runtime.exs
import Config

config :ex_gram, token: System.fetch_env!("BOT_TOKEN")
```

It sets the same `:ex_gram, :token` key as `config/config.exs`, so the placeholder compiled
from the committed file is replaced at boot and a release never uses it. Export the real
token the same way locally:

```bash
export BOT_TOKEN="123456:your-real-token"
```

`System.fetch_env!/1` raises at boot when `BOT_TOKEN` is unset, so the application fails
loudly instead of starting a bot that never receives anything.

The `token:` option of the bot wins over this key. A single bot does not need it, so the
supervision tree below leaves it out; [Multiple Bots](multiple-bots.md) uses it to give each
bot its own token.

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
- no `token:` here - the bot reads the `:ex_gram, :token` key; adding `token:` to this list overrides it for that bot

## Run Your Bot

Start your bot:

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

The supervisor started without a token. The error message names the `token:` option of the
bot and the `:ex_gram, :token` key: set the key in `config/config.exs`, have
`config/runtime.exs` fill it from `BOT_TOKEN`, or pass `token:` to the bot.

### Bot doesn't respond

1. Verify your token is correct
2. Check logs for errors: `Logger.configure(level: :debug)`

### "Registry.ExGram not started"

Make sure `ExGram` is in your supervision tree before your bot.
