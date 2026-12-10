defmodule ExGram.Bot do
  @moduledoc """
  Bot creation helper.

  Usage:

  - Create one or more bots

  ``` elixir
  defmodule MyBot do
    use ExGram.Bot, name: :my_bot, setup_commands: true

    command("echo", description: "Echo the message back to the user")

    middleware(ExGram.Middleware.IgnoreUsername)

    # Command received as `:echo` instead of `"echo"` because it was configured as a command before
    def handle({:command, :echo, %{text: t}}, cnt) do
      cnt |> answer(t)
    end

    def handle(msg, _cnt) do
      IO.puts("Unknown message " <> inspect(msg))
    end
  end
  ```

  - Add `ExGram` and your bots to your application children

  ``` elixir
  children = [
    # ...
    ExGram,
    {MyBot, [method: :polling, token: "bot_token"]}
  ]
  ```
  """
  alias ExGram.Cnt

  @type middleware_fn() :: (Cnt.t(), opts :: any() -> Cnt.t())
  @type middleware() :: {module() | middleware_fn(), opts :: any()}

  defmacro __using__(opts) do
    name = Keyword.get(opts, :name) || raise ArgumentError, "name parameter is mandatory"
    module_opts = Keyword.take(opts, [:username, :setup_commands, :get_me])

    quote location: :keep do
      @behaviour ExGram.Handler

      use ExGram.Middleware.Builder

      import ExGram.Dsl

      require Logger

      def name, do: unquote(name)

      def child_spec(opts) do
        opts = Keyword.merge(unquote(module_opts), opts)
        ExGram.Bot.Supervisor.child_spec(opts, __MODULE__)
      end

      def start_link(opts) do
        opts = Keyword.merge(unquote(module_opts), opts)
        ExGram.Bot.Supervisor.start_link(opts, __MODULE__)
      end

      defoverridable start_link: 1, child_spec: 1

      # Default implementations

      @impl ExGram.Handler
      def init(_opts) do
        :ok
      end

      def message(from, message) do
        GenServer.call(name(), {:message, from, message})
      end

      @impl ExGram.Handler
      def handle(msg, _cnt) do
        handle_error(%ExGram.Error{
          code: :not_handled,
          message: "Message not handled: #{inspect(msg)}"
        })
      end

      @impl ExGram.Handler
      def handle_error(%ExGram.Error{code: :not_handled} = error), do: error

      # A handler that answers, gets an API error and returns normally leaves no other trace,
      # so the default callback is the only place this failure can be reported.
      def handle_error(error) do
        case error do
          %ExGram.Error{code: code, metadata: metadata} ->
            # Structs are maps but have no Access, so a pattern match is the only safe read.
            method =
              case metadata do
                %{method: m} when is_binary(m) -> " in #{m}"
                _ -> ""
              end

            # Errors with no code (bad cast, bad token) would otherwise read "code nil".
            code_label = if code == nil, do: "", else: "code #{inspect(code)}: "

            # A long API description must not flood the log: the logged line is cut
            # at about 500 characters while the returned error keeps its full message.
            message = Exception.message(error)

            message =
              if String.length(message) > 500,
                do: String.slice(message, 0, 500) <> "...",
                else: message

            Logger.error("ExGram error#{method}: #{code_label}#{message}")

          other ->
            Logger.error("ExGram error: #{inspect(other, limit: 50, printable_limit: 500)}")
        end

        error
      end

      defoverridable ExGram.Handler
    end
  end
end
