defmodule ExGram.Dispatcher do
  @moduledoc """
  Named GenServer process that receives updates, applies middlewares for the bot,
  and calls the bot's `c:ExGram.Handler.handle/2` callback.

  This module is started automatically by the bot's supervisor and shouldn't be
  interacted with directly in most cases.

  ## Handler Mode

  The `handler_mode` option controls how the handler is executed after an update
  arrives:

    * `:async` (default in production) - the handler is spawned in a separate process.
      The dispatcher returns immediately after receiving the update, and the handler
      runs concurrently.
    * `:sync` - the handler runs inline inside the dispatcher's `handle_call`. The
      caller blocks until the full pipeline (middlewares + handler + API calls) has
      completed. **`ExGram.Test.start_bot/3` defaults to `:sync`** so that
      `ExGram.Test.push_update/2` is fully synchronous in tests.

  The `handler_mode` can be set as a bot startup option:

      # In production (default)
      MyApp.Bot.start_link(handler_mode: :async)

      # In tests via ExGram.Test.start_bot/3 (default)
      ExGram.Test.start_bot(context, MyApp.Bot)
      # equivalent to:
      ExGram.Test.start_bot(context, MyApp.Bot, handler_mode: :sync)
  """

  use GenServer

  alias ExGram.Bot
  alias ExGram.BotInit.GetMe
  alias ExGram.Cnt
  alias ExGram.Model
  alias OpentelemetryExGram.Propagator

  require Logger

  @type init_opts() :: [
          setup_commands: boolean(),
          handler_mode: :sync | :async | nil,
          get_me: boolean()
        ]
  @type custom_key() :: any()

  @type parsed_message() ::
          {:command, key :: String.t() | custom_key(), Model.Message.t()}
          | {:text, String.t(), Model.Message.t()}
          | {:regex, key :: custom_key(), Model.Message.t()}
          | {:location, Model.Location.t()}
          | {:message, Model.Message.t()}
          | {:callback_query, Model.CallbackQuery.t()}
          | {:inline_query, Model.InlineQuery.t()}
          | {:edited_message, Model.Message.t()}
          | {:pinned_message, Model.Message.t()}
          | {:update, Model.Update.t()}

  @type t() :: %__MODULE__{
          name: atom(),
          bot_info: Model.BotFullInfo.t() | nil,
          bot_module: module() | nil,
          dispatcher_name: atom(),
          extra_info: map(),
          init_opts: init_opts(),
          commands: %{String.t() => map()},
          regex: [Regex.t()],
          middlewares: [Bot.middleware()],
          bot_inits: [{module(), keyword()}],
          handler: {module(), atom()},
          handler_mode: :sync | :async,
          error_handler: {module(), atom()}
        }

  defstruct name: __MODULE__,
            bot_info: nil,
            bot_module: nil,
            dispatcher_name: __MODULE__,
            extra_info: %{},
            init_opts: [setup_commands: false],
            commands: %{},
            regex: [],
            middlewares: [],
            bot_inits: [],
            handler: nil,
            handler_mode: :async,
            error_handler: nil

  @spec new(Enumerable.t()) :: t()
  def new(overrides \\ %{}) do
    struct!(__MODULE__, overrides)
  end

  @spec init_state(atom(), module(), init_opts(), map()) :: t()
  def init_state(name, module, opts, extra_info) when is_atom(name) and is_atom(module) do
    handler_mode =
      case Keyword.get(opts, :handler_mode, :async) do
        :async -> :async
        :sync -> :sync
        other -> raise ArgumentError, "Invalid handler_mode: #{inspect(other)}. Expected :async or :sync."
      end

    %__MODULE__{
      name: name,
      bot_module: module,
      dispatcher_name: name,
      extra_info: extra_info,
      init_opts: opts,
      commands: prepare_commands(module.commands()),
      regex: module.regexes(),
      middlewares: module.middlewares(),
      bot_inits: build_framework_inits(module, opts) ++ module.bot_inits(),
      handler: {module, :handle},
      handler_mode: handler_mode,
      error_handler: {module, :handle_error}
    }
  end

  @spec prepare_commands([Keyword.t()]) :: %{String.t() => map()}
  defp prepare_commands(commands) when is_list(commands) do
    commands
    |> Enum.flat_map(fn command ->
      command_map = Map.new(command)
      base_entry = {command_map.command, command_map}

      # Add lang command variations
      lang_entries =
        for {_lang_code, overrides} <- command_map[:lang] || [],
            lang_command = overrides[:command],
            lang_command != nil do
          {lang_command, command_map}
        end

      [base_entry | lang_entries]
    end)
    |> Map.new()
  end

  @spec start_link(t()) :: GenServer.on_start()
  def start_link(%__MODULE__{dispatcher_name: name} = state) do
    GenServer.start_link(__MODULE__, state, name: name)
  end

  @impl GenServer
  def init(%__MODULE__{} = state) do
    Process.flag(:trap_exit, true)
    start_time = ExGram.Telemetry.start([:bot, :init], %{bot: state.name})
    {:ok, state, {:continue, {:initialize_bot, start_time}}}
  end

  @impl GenServer
  def handle_continue({:initialize_bot, start_time}, %__MODULE__{} = state) do
    token = ExGram.Token.fetch(bot: state.name)
    opts = [bot: state.name, token: token, extra_info: state.extra_info]

    case execute_bot_inits(state, opts) do
      {:ok, state} ->
        opts = Keyword.put(opts, :extra_info, state.extra_info)

        state.bot_module.init(opts)

        ExGram.Telemetry.stop([:bot, :init], start_time, %{bot: state.name})
        {:noreply, state}

      {:error, module, reason} ->
        meta = %{bot: state.name, error_module: module}

        ExGram.Telemetry.exception([:bot, :init], start_time, :error, reason, [], meta)

        {:stop, {:shutdown, {:on_bot_init_failed, module, reason}}, state}
    end
  rescue
    error ->
      meta = %{bot: state.name, error_module: nil}
      ExGram.Telemetry.exception([:bot, :init], start_time, :error, error, __STACKTRACE__, meta)
      reraise error, __STACKTRACE__
  catch
    kind, reason ->
      meta = %{bot: state.name, error_module: nil}
      ExGram.Telemetry.exception([:bot, :init], start_time, kind, reason, __STACKTRACE__, meta)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  defp execute_bot_inits(state, opts) do
    result =
      Enum.reduce_while(state.bot_inits, {:ok, state.extra_info}, fn {module, hook_opts}, {:ok, acc_extra} ->
        init_opts = hook_opts |> Keyword.merge(opts) |> Keyword.put(:extra_info, acc_extra)

        case module.on_bot_init(init_opts) do
          :ok ->
            {:cont, {:ok, acc_extra}}

          {:ok, extra} when is_map(extra) ->
            {:cont, {:ok, Map.merge(acc_extra, extra)}}

          {:error, reason} ->
            {:halt, {:error, module, reason}}
        end
      end)

    with {:ok, extra_info} <- result,
         {:ok, bot_info, extra_info} <- extract_get_me_bot_info(extra_info) do
      {:ok, %{state | extra_info: extra_info, bot_info: bot_info}}
    end
  end

  defp extract_get_me_bot_info(extra_info) do
    case Map.pop(extra_info, GetMe.extra_key()) do
      {nil, extra_info} -> {:ok, nil, extra_info}
      {%ExGram.Model.BotFullInfo{} = bot_info, extra_info} -> {:ok, bot_info, extra_info}
      _ -> {:error, GetMe, :invalid_user_info}
    end
  end

  @impl GenServer
  def terminate(_reason, %__MODULE__{} = state) do
    ExGram.Telemetry.emit([:bot, :shutdown], %{bot: state.name})
  end

  defp build_framework_inits(module, opts) do
    inits = []

    inits =
      if Keyword.get(opts, :setup_commands, false),
        do: [{ExGram.BotInit.SetupCommands, [bot_module: module]} | inits],
        else: inits

    inits = if Keyword.get(opts, :get_me, true), do: [{GetMe, []} | inits], else: inits
    # Result: GetMe first (prepended last), then SetupCommands, then user hooks
    inits
  end

  @impl GenServer
  def handle_call({:update, update}, _from, %__MODULE__{} = state) do
    start_meta = %{bot: state.name, update: update}
    start_time = ExGram.Telemetry.start(:update, start_meta)

    try do
      cnt = %{default_context(state) | update: update}
      cnt = apply_middlewares(cnt)

      if !halted?(cnt) do
        info = extract_info(cnt)
        call_handler(info, cnt, state)
      end

      stop_meta = %{bot: state.name, context: cnt, halted: halted?(cnt)}
      ExGram.Telemetry.stop(:update, start_time, stop_meta)
    rescue
      e ->
        ExGram.Telemetry.exception(:update, start_time, :error, e, __STACKTRACE__, start_meta)
        reraise e, __STACKTRACE__
    catch
      kind, reason ->
        ExGram.Telemetry.exception(:update, start_time, kind, reason, __STACKTRACE__, start_meta)
        :erlang.raise(kind, reason, __STACKTRACE__)
    end

    {:reply, :ok, state}
  end

  def handle_call({:message, origin, msg}, from, %__MODULE__{} = state) do
    bot_message = {:bot_message, origin, msg}

    cnt = build_context_with_middlewares(state, bot_message, %{from: from})

    if halted?(cnt) do
      {:reply, :halted, state}
    else
      response = call_handler(bot_message, cnt, state)
      {:reply, response, state}
    end
  end

  def handle_call(msg, from, %__MODULE__{} = state) do
    message = {:call, msg}

    cnt = build_context_with_middlewares(state, message, %{from: from})

    if halted?(cnt) do
      {:reply, :halted, state}
    else
      response = call_handler(message, cnt, state)
      {:reply, response, state}
    end
  end

  # EditedMessage
  # ChannelPost
  # EditedChannelPost
  # InlineQuery
  # ChosenInlineResult

  @impl GenServer
  def handle_cast(msg, %__MODULE__{} = state) do
    message = {:cast, msg}
    cnt = build_context_with_middlewares(state, message)

    if !halted?(cnt) do
      call_handler(message, cnt, state)
    end

    {:noreply, state}
  end

  @impl GenServer
  def handle_info(msg, %__MODULE__{} = state) do
    message = {:info, msg}
    cnt = %{default_context(state) | message: message}
    cnt = apply_middlewares(cnt)

    if !halted?(cnt) do
      call_handler(message, cnt, state)
    end

    {:noreply, state}
  end

  # A middleware can stop the pipeline by setting `halted` itself or by calling
  # `ExGram.Middleware.halt/1`, which sets `middleware_halted`. Every entry point asks this,
  # so a halted request behaves the same however it arrived.
  defp halted?(%Cnt{} = cnt), do: cnt.halted || cnt.middleware_halted

  @spec default_context(t()) :: Cnt.t()
  defp default_context(%__MODULE__{
         name: name,
         bot_info: bot_info,
         extra_info: extra_info,
         middlewares: middlewares,
         commands: commands,
         regex: regex
       }) do
    %Cnt{
      name: name,
      bot_info: bot_info,
      halted: false,
      middlewares: middlewares,
      commands: commands,
      regex: regex,
      extra: extra_info
    }
  end

  defp build_context_with_middlewares(state, message, extra \\ %{}) do
    %{default_context(state) | message: message}
    |> ExGram.Middleware.add_extra(extra)
    |> apply_middlewares()
  end

  @spec handle_text(String.t(), Cnt.t()) ::
          {:command, key :: String.t() | custom_key(), text :: String.t()}
          | {:text, String.t()}
          | {:regex, key :: custom_key(), text :: String.t()}
  defp handle_text("/" <> text, %Cnt{commands: commands}) do
    {cmd, text} =
      case String.split(text, ~r/\s/, parts: 2) do
        [cmd] -> {cmd, ""}
        [cmd, rest] -> {cmd, rest}
      end

    case Map.get(commands, cmd) do
      %{name: name} -> {:command, name, text}
      nil -> {:command, cmd, text}
    end
  end

  defp handle_text(text, %Cnt{regex: []}) do
    {:text, text}
  end

  defp handle_text(text, %Cnt{regex: regex}) do
    case Enum.find(regex, &Regex.match?(Keyword.get(&1, :regex), text)) do
      nil -> {:text, text}
      reg -> {:regex, Keyword.get(reg, :name), text}
    end
  end

  defp handle_message_text(text, message, field, cnt) do
    case handle_text(text, cnt) do
      {:command, key, rest} -> {:command, key, %{message | field => rest}}
      {:text, _rest} -> {:text, text, message}
      {:regex, key, _rest} -> {:regex, key, message}
    end
  end

  @spec extract_info(Cnt.t()) :: parsed_message()
  defp extract_info(%Cnt{update: %{message: %{text: text} = message}} = cnt) when is_binary(text) do
    handle_message_text(text, message, :text, cnt)
  end

  defp extract_info(%Cnt{update: %{message: %{caption: text} = message}} = cnt) when is_binary(text) do
    handle_message_text(text, message, :caption, cnt)
  end

  defp extract_info(%Cnt{update: %{message: %{location: %{} = location}}}) do
    {:location, location}
  end

  defp extract_info(%Cnt{update: %{message: %{pinned_message: %{} = message}}}) do
    {:pinned_message, message}
  end

  defp extract_info(%Cnt{update: %{message: %{} = message}}) do
    {:message, message}
  end

  defp extract_info(%Cnt{update: %{callback_query: %{} = callback_query}}) do
    {:callback_query, callback_query}
  end

  defp extract_info(%Cnt{update: %{inline_query: %{} = inline_query}}) do
    {:inline_query, inline_query}
  end

  defp extract_info(%Cnt{update: %{edited_message: %{} = edited_message}}) do
    {:edited_message, edited_message}
  end

  # channel_post
  # edited_channel_post
  # chosen_inline_result
  # shipping_query
  # pre_checkout_query
  defp extract_info(%Cnt{update: update}) do
    {:update, update}
  end

  defp apply_middlewares(%Cnt{middlewares: []} = cnt), do: cnt
  defp apply_middlewares(%Cnt{halted: true} = cnt), do: cnt
  defp apply_middlewares(%Cnt{middleware_halted: true} = cnt), do: cnt

  defp apply_middlewares(%Cnt{middlewares: [{fun, opts} | rest]} = cnt) when is_function(fun, 2) do
    start_meta = %{bot: cnt.name, middleware: fun, context: cnt}
    start_time = ExGram.Telemetry.start(:middleware, start_meta)

    result_cnt =
      try do
        result = fun.(%{cnt | middlewares: rest}, opts)

        stop_meta = %{bot: cnt.name, middleware: fun, context: result, halted: halted?(result)}

        ExGram.Telemetry.stop(:middleware, start_time, stop_meta)
        result
      rescue
        e ->
          ExGram.Telemetry.exception(:middleware, start_time, :error, e, __STACKTRACE__, start_meta)
          reraise e, __STACKTRACE__
      catch
        kind, reason ->
          ExGram.Telemetry.exception(:middleware, start_time, kind, reason, __STACKTRACE__, start_meta)
          :erlang.raise(kind, reason, __STACKTRACE__)
      end

    apply_middlewares(result_cnt)
  end

  defp apply_middlewares(%Cnt{middlewares: [{module, opts} | rest]} = cnt) when is_atom(module) do
    start_meta = %{bot: cnt.name, middleware: module, context: cnt}
    start_time = ExGram.Telemetry.start(:middleware, start_meta)

    result_cnt =
      try do
        init_opts = module.init(opts)
        result = module.call(%{cnt | middlewares: rest}, init_opts)

        stop_meta = %{bot: cnt.name, middleware: module, context: result, halted: halted?(result)}

        ExGram.Telemetry.stop(:middleware, start_time, stop_meta)
        result
      rescue
        e ->
          ExGram.Telemetry.exception(:middleware, start_time, :error, e, __STACKTRACE__, start_meta)
          reraise e, __STACKTRACE__
      catch
        kind, reason ->
          ExGram.Telemetry.exception(:middleware, start_time, kind, reason, __STACKTRACE__, start_meta)
          :erlang.raise(kind, reason, __STACKTRACE__)
      end

    apply_middlewares(result_cnt)
  end

  defp apply_middlewares(%Cnt{middlewares: [_ | rest]} = cnt) do
    apply_middlewares(%{cnt | middlewares: rest})
  end

  defp call_handler(info, cnt, state) do
    case state.handler_mode do
      :async ->
        # Propagator.spawn/1 captures the current OTel context
        # and attaches it inside the spawned process, so spans created
        # by the handler are correctly linked to the parent update span.
        Propagator.spawn(fn -> do_call_handler(info, cnt, state) end)

      _ ->
        do_call_handler(info, cnt, state)
    end
  end

  defp do_call_handler(info, cnt, %__MODULE__{handler: {module, method}} = state) do
    start_meta = %{bot: state.name, handler: module, context: cnt}
    start_time = ExGram.Telemetry.start(:handler, start_meta)

    try do
      result = apply(module, method, [info, cnt])
      ExGram.Telemetry.stop(:handler, start_time, Map.put(start_meta, :result_context, result))

      case result do
        %Cnt{} = cnt ->
          # Checked before send_answers/1, which sets halted itself once answers are sent:
          # a handler halt with nothing sent reads as :halted, as a middleware halt does.
          if halted?(cnt) and cnt.responses == [] do
            :halted
          else
            %Cnt{responses: responses} = ExGram.Dsl.send_answers(cnt)
            handle_responses(responses, state)
          end

        # The default handle/2 returns this when no pattern matched, so it is the ordinary path.
        %ExGram.Error{code: :not_handled} ->
          :noop

        _ ->
          Logger.warning(
            "Handler #{inspect(module)}.#{method}/2 returned #{describe_return(result)} instead of a context, " <>
              "so any answers it queued were discarded"
          )

          :noop
      end
    rescue
      e ->
        ExGram.Telemetry.exception(:handler, start_time, :error, e, __STACKTRACE__, start_meta)
        reraise e, __STACKTRACE__
    catch
      kind, reason ->
        ExGram.Telemetry.exception(:handler, start_time, kind, reason, __STACKTRACE__, start_meta)
        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  # The returned value can be large or hold user data, so the warning names its shape only.
  # Only these names are echoed: any other atom may have been built from input by the handler.
  @named_atoms [:ok, :error, :noop, nil, true, false]

  defp describe_return(value) when value in @named_atoms, do: inspect(value)
  defp describe_return(value) when is_atom(value), do: "an atom"

  defp describe_return(value) when is_tuple(value) and elem(value, 0) in @named_atoms,
    do: "a tuple starting with #{inspect(elem(value, 0))}"

  defp describe_return(value) when is_tuple(value), do: "a tuple"
  defp describe_return(value) when is_map(value), do: "a map"
  defp describe_return(value) when is_list(value), do: "a list"
  defp describe_return(value) when is_binary(value), do: "a string"
  defp describe_return(value) when is_number(value), do: "a number"
  defp describe_return(_value), do: "a value that is not a context"

  defp handle_responses([], _state), do: []

  defp handle_responses([{:error, error} | rest], %{error_handler: {module, method}} = state) do
    apply(module, method, [error])
    handle_responses(rest, state)
  end

  defp handle_responses([value | rest], state) do
    [value | handle_responses(rest, state)]
  end
end
