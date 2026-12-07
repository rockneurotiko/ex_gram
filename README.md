# ExGram

<p align="center"><img src="https://raw.githubusercontent.com/rockneurotiko/ex_gram/refs/heads/master/assets/ex_gram_logo.png" alt="ExGram" height="300px"></p>

[![Hex.pm](https://img.shields.io/hexpm/v/ex_gram.svg?logo=elixir)](http://hex.pm/packages/ex_gram)
[![Documentation](http://img.shields.io/badge/hex.pm-docs-green.svg?style=flat&logo=elixir)](https://hexdocs.pm/ex_gram)
[![Hex.pm](https://img.shields.io/hexpm/dt/ex_gram.svg)](https://hex.pm/packages/ex_gram)
[![Hex.pm](https://img.shields.io/hexpm/dw/ex_gram.svg)](https://hex.pm/packages/ex_gram)
[![Build Status](https://github.com/rockneurotiko/ex_gram/actions/workflows/ci.yml/badge.svg)](https://github.com/rockneurotiko/ex_gram/actions/workflows/ci.yml)

**ExGram** is a powerful Elixir library for building Telegram Bots. Use the low-level API for fine-grained control, or leverage the opinionated framework for rapid bot development.

## Features

- **Automatic API Generation** - Always up-to-date with the latest [Telegram Bot API](https://core.telegram.org/bots/api)
- **Flexible DSL** - Build responses elegantly with the context-based DSL
- **Polling & Webhooks** - Choose the update method that fits your needs
- **Easy discovery of the API** - Complete typespecs and documentation for all methods and models
- **Middleware System** - Add authentication, logging, and custom processing
- **Message Entities Builder** - Easily format messages without Markdown/HTML escaping
- **Multiple Bots** - Run multiple different bots, or instances of the same bot in a single application
- **Production Ready** - Battle-tested in real-world applications

## Quick Start

### Installation

Create a project with a supervision tree:

```bash
mix new my_app --sup
cd my_app
```

Add to your `mix.exs`:

```elixir
def deps do
  [
    {:ex_gram, "~> 0.72"},
    {:jason, ">= 1.0.0"},
    {:req, "~> 0.6.1 or ~> 0.7"}  # HTTP adapter
  ]
end
```

Fetch the dependencies:

```bash
mix deps.get
```

Configure the adapter in `config/config.exs`, creating the file if your project does not have one:

```elixir
# config/config.exs
import Config

config :ex_gram, adapter: ExGram.Adapter.Req

# The classic layout: one file per environment, imported when it runs.
import_config "#{config_env()}.exs"
```

That last line is what makes `config/test.exs`, or any other environment file you add,
take effect. Create the file of every environment that boots the project (`dev.exs`,
`test.exs`, `prod.exs`), because `Config` raises on an import it cannot read.

Configure the formatter (Optional):

```elixir
# .formatter.exs
[
    # ....
    import_deps: [:ex_gram] # Add :ex_gram here
]
```

### Your First Bot

Generate a bot module:

```bash
mix bot.new
```

The task writes `lib/my_app/bot.ex` with handlers for `/start` and `/help`. Replace its contents with your own handlers:

```elixir
# lib/my_app/bot.ex
defmodule MyApp.Bot do
  use ExGram.Bot, name: :my_app, setup_commands: true

  import ExGram.Dsl.Keyboard

  command("start")
  command("help", description: "Show help")

  middleware(ExGram.Middleware.IgnoreUsername)

  def handle({:command, :start, _}, context) do
    answer(context, "Welcome! I'm your bot.")
  end

  def handle({:command, :help, _}, context) do
    message = """
    Available commands:
    /start - Start the bot
    /help - Show this help
    """

    keyboard =
      keyboard :inline do
        row do
          button "Test button", callback_data: "button"
        end
      end

    answer(context, message, reply_markup: keyboard)
  end

  def handle({:callback_query, %{data: "button"}}, context) do
    context
    |> answer_callback("Button clicked!")
    |> edit(:inline, "You clicked the button!")
  end
end
```

Add `ExGram` and your bot to the `children` list in `lib/my_app/application.ex`:

```elixir
children = [
  ExGram,
  {MyApp.Bot, [method: :polling]}
]
```

The bot reads its token from the `:ex_gram, :token` key. `config/config.exs` is committed
and compiled into every release, so a token written there travels with the source. Set the
key in `config/runtime.exs` instead: it runs at boot and overrides what the compiled config
holds.

```elixir
# config/runtime.exs
import Config

config :ex_gram, token: System.fetch_env!("BOT_TOKEN")
```

That file is evaluated for every environment, `test` included, so `BOT_TOKEN` needs a value
for `mix test` and for CI too or the project cannot boot. Tests that start the bot give it
`method: :test` and the test adapter, as the [Testing](guides/testing.md) guide shows, so a
test run does not poll Telegram. Start the bot with the token from
[@BotFather](https://t.me/botfather) in `BOT_TOKEN`:

```bash
export BOT_TOKEN="YOUR_BOT_TOKEN"
mix run --no-halt
```

## DSL Functions

The ExGram DSL builds actions on the context that execute after your handler returns.

### Sending Messages

```elixir
context 
|> answer("Hello!")
|> answer_document({:file, "/path/to/file.pdf"})
```

### Inline Keyboards

- With the DSL

```elixir
import ExGram.Dsl.Keyboard

markup = 
  keyboard :inline do
    row do
      button "Button text", callback_data: "button"
    end
  end
  
answer(context, "Choose:", reply_markup: markup)
```

- With a helper method

```elixir
markup = create_inline_keyboard([
  [%{text: "Button", callback_data: "button"}]
])
answer(context, "Choose:", reply_markup: markup)
```

### Editing & Deleting

```elixir
edit(context, "Updated message")
edit_markup(context, new_keyboard)
delete(context)
```

### Callback Queries & Inline Queries

```elixir
answer_callback(context, "Processing...")
answer_inline_query(context, results)
```

### Use steps results

```elixir
context
|> answer("Important message!")
|> on_result(fn 
  {:ok, message}, name ->
    ExGram.pin_chat_message(message.chat.id, message.message_id, bot: name)
    
  error, _name ->
    error
end)
```

### Extracting Information

```elixir
extract_id(context)           # Chat ID
extract_user(context)         # User
extract_message_id(context)   # Message ID
extract_update_type(context)  # Update type
extract_message_type(context) # Message type
```

### Low-Level API

Use ExGram as a library without the framework. An HTTP adapter is still required: install Req
or Tesla, or configure your own, as described in the [Installation](guides/installation.md)
guide. Without one, every call fails.

Every method takes the token itself, so there is no bot process to start:

```elixir
token = System.fetch_env!("BOT_TOKEN")

ExGram.send_photo(chat_id, {:file, "photo.jpg"}, token: token)
ExGram.get_me(token: token)
```

With the token configured as above, a call can leave it out: `ExGram.get_me()` reads the
`:ex_gram, :token` key.

All methods return `{:ok, result} | {:error, ExGram.Error.t()}` and have bang variants:

```elixir
{:ok, message} = ExGram.send_message(chat_id, "Hello")
message = ExGram.send_message!(chat_id, "Hello")  # Raises on error
```


See the [Sending Messages](guides/sending-messages.md) guide for a complete reference or the [Cheatsheet](guides/cheatsheet.md) for a quick overview.

## Documentation

### Getting Started

- [Installation](guides/installation.md) - HTTP adapters, JSON engines, configuration
- [Getting Started](guides/getting-started.md) - Create your first bot

### Building Bots

- [Handling Updates](guides/handling-updates.md) - Process commands, messages, and other updates
- [Sending Messages](guides/sending-messages.md) - DSL philosophy and response building
- [Define commands](guides/commands.md) - Clearly define you bot's commands, with options for different scopes and languages

### Intermediate

- [Router](guides/router.md) - Declarative routing DSL for organizing complex bots
- [FSM](guides/fsm.md) - Finite state machine conversation flows
- [Polling and Webhooks](guides/polling-and-webhooks.md) - Configure update methods
- [Message Entities](guides/message-entities.md) - Format messages without dealing with MarkdownV2 or HTML
- [Middlewares](guides/middlewares.md) - Add preprocessing logic
- [Low-Level API](guides/low-level-api.md) - Direct API calls for complex scenarios

### Advanced

- [Multiple Bots](guides/multiple-bots.md) - Run multiple bots in one application
- [Bot Init Hooks](guides/bot-init-hooks.md) - Run custom code during bot startup
- [Testing](guides/testing.md) - Test your bots

### Deployment

- [Fly.io](guides/flyio.md) - Deploy your bot to production

### Reference

- [Cheatsheet](guides/cheatsheet.md) - Quick reference for common patterns
- [HexDocs](https://hexdocs.pm/ex_gram) - Complete API documentation

## Ecosystem

Companion libraries that extend ExGram. If you have a library that extends ExGram feel free to open a discussion to add it here:

- **[ExGram Router](https://hex.pm/packages/ex_gram_router)** - A declarative routing DSL that replaces `handle/2` pattern-match chains with composable `scope`/`filter`/`handle` blocks. Includes built-in filters for commands, text, callback queries, and more, plus mix tasks for inspecting your bot's route tree. See the [Router guide](guides/router.md).
- **[ExGram FSM](https://hex.pm/packages/ex_gram_fsm)** - Finite state machine conversation management with named flows, validated transitions, pluggable storage backends, and automatic ExGram.Router integration. See the [FSM guide](guides/fsm.md).

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

## License

Beer-Ware License. See [LICENSE](LICENSE) for details.

## Links

- [Telegram Bot API Documentation](https://core.telegram.org/bots/api)
- [HexDocs](https://hexdocs.pm/ex_gram)
- [Hex Package](https://hex.pm/packages/ex_gram)
- [telegram_api_json](https://github.com/rockneurotiko/telegram_api_json) - API JSON generator
