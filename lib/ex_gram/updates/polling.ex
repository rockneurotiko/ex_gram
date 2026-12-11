defmodule ExGram.Updates.Polling do
  @moduledoc """
  Updates implementation using the polling method.

  This GenServer continuously polls the Telegram Bot API for new updates using
  `ExGram.get_updates!/1` with long polling (50 second timeout by default).

  Automatically deletes any existing webhook on startup (configurable with
  `:delete_webhook` option).

  A rate-limited request waits the `retry_after` hint, clamped between one polling interval
  and an hour, before asking again. A request that fails any other way, or without a hint,
  waits five seconds. An authentication error stops this worker instead of
  retrying with a token the Bot API has already rejected.

  The three waits are configurable per bot, through
  `method: {:polling, polling_timeout: ms, error_polling_timeout: ms, max_retry_delay: ms}`
  or the `:polling` application config: the interval between successful
  fetches (100 ms by default), the wait after a failure with no usable hint
  (5_000 ms), and the longest a `retry_after` hint is waited out
  (3_600_000 ms). `max_retry_delay` must be at least `polling_timeout`, or
  startup raises. Short values keep tests off the real clock while leaving
  the default behaviour unchanged.

  Configured with `config :ex_gram, updates: ExGram.Updates.Polling, polling: [...]`.

  See the [Polling and Webhooks guide](polling-and-webhooks.md) for more details.
  """

  # :transient so the stop on an authentication error is not restarted by the supervisor.
  use GenServer, restart: :transient

  require Logger

  @polling_timeout 100
  @error_polling_timeout 5_000
  @rate_limit_code 429
  @authentication_code 401
  # Waiting longer than this is a silent death for the bot, not a backoff.
  @max_retry_delay 60 * 60 * 1000

  def start_link(%{bot: bot, token: token} = opts) do
    opts = Map.drop(opts, [:bot, :token])
    GenServer.start_link(__MODULE__, {:ok, bot, token, opts})
  end

  def init({:ok, bot, token, opts}) do
    Process.flag(:trap_exit, true)
    start_time = ExGram.Telemetry.start([:updates, :init], %{bot: bot, method: :polling})
    opts = :ex_gram |> ExGram.Config.get(:polling, []) |> Keyword.merge(Keyword.new(opts))

    if max_retry_delay(opts) < polling_timeout(opts) do
      raise ArgumentError,
            "max_retry_delay (#{inspect(max_retry_delay(opts))}) must be at least " <>
              "polling_timeout (#{inspect(polling_timeout(opts))})"
    end

    if Keyword.get(opts, :delete_webhook, true) do
      # Clean webhook
      ExGram.delete_webhook(token: token)
    end

    timer = Process.send_after(self(), {:fetch, :update_id}, polling_timeout(opts))
    ExGram.Telemetry.stop([:updates, :init], start_time, %{bot: bot, method: :polling})
    {:ok, {bot, token, -1, opts, timer}}
  end

  def terminate(_reason, {bot, _token, _uid, _opts, _timer}) do
    ExGram.Telemetry.emit([:updates, :shutdown], %{bot: bot, method: :polling})
  end

  def handle_cast({:fetch, :update_id} = m, state), do: handle_info(m, state)

  def handle_info({:fetch, :update_id}, {bot, token, uid, opts, timer} = state) do
    start_meta = %{bot: bot}
    start_time = ExGram.Telemetry.start(:polling, start_meta)

    try do
      case get_updates(token, uid, opts) do
        {:ok, updates} ->
          send_updates(updates, bot)

          nid = next_pid(uid, updates)

          ExGram.Telemetry.stop(:polling, start_time, %{bot: bot, updates_count: length(updates)})

          {:noreply, later({bot, token, nid, opts, timer}, polling_timeout(opts))}

        {:error, %ExGram.Error{code: @authentication_code} = error} ->
          ExGram.Telemetry.stop(:polling, start_time, %{bot: bot, updates_count: 0})
          {:stop, {:shutdown, {:authentication_failed, error.code}}, state}

        {:error, %ExGram.Error{} = error} ->
          ExGram.Telemetry.stop(:polling, start_time, %{bot: bot, updates_count: 0})
          {:noreply, later(state, retry_delay(error, opts))}
      end
    rescue
      e ->
        ExGram.Telemetry.exception(:polling, start_time, :error, e, __STACKTRACE__, start_meta)
        reraise e, __STACKTRACE__
    catch
      kind, reason ->
        ExGram.Telemetry.exception(:polling, start_time, kind, reason, __STACKTRACE__, start_meta)
        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  def handle_info(unknown_message, state) do
    Logger.debug("Polling updates received an unknown message #{inspect(unknown_message)}")

    {:noreply, state}
  end

  @default_opts [limit: 100, timeout: 50]
  defp get_updates(token, uid, opts) do
    opts = Keyword.take(opts, [:allowed_updates])

    opts =
      @default_opts
      |> Keyword.merge(opts)
      |> Keyword.put(:offset, uid)
      |> Keyword.put(:token, token)

    try do
      {:ok, ExGram.get_updates!(opts)}
    rescue
      e in ExGram.Error ->
        Logger.error("[ExGram] Error fetching updates: #{Exception.message(e)}")
        {:error, e}
    end
  end

  # Waits run on an explicit timer, not the GenServer timeout: system messages such as
  # :sys.get_state/1 restart a callback timeout in full, and any other message used to
  # re-arm it at the polling interval. A pending timer here is untouched by both.
  defp later({_bot, _token, _uid, _opts, timer} = state, delay) do
    if timer, do: Process.cancel_timer(timer)
    ref = Process.send_after(self(), {:fetch, :update_id}, delay)
    put_elem(state, 4, ref)
  end

  # A rate limit with a wait hint waits that hint, clamped to what this worker can wait out: a
  # zero would poll as fast as the API answers, and a timer above 4 294 967 295 ms raises, which
  # crashes the worker. Anything else waits five seconds, so a hintless rate limit or a transient
  # network failure does not retry on the 100 ms polling interval.
  defp retry_delay(%ExGram.Error{code: @rate_limit_code, retry_after: seconds}, opts)
       when is_integer(seconds) and seconds >= 0 do
    seconds |> Kernel.*(1000) |> max(polling_timeout(opts)) |> min(max_retry_delay(opts))
  end

  defp retry_delay(_error, opts), do: error_polling_timeout(opts)

  defp polling_timeout(opts), do: Keyword.get(opts, :polling_timeout, @polling_timeout)

  defp error_polling_timeout(opts), do: Keyword.get(opts, :error_polling_timeout, @error_polling_timeout)

  defp max_retry_delay(opts), do: Keyword.get(opts, :max_retry_delay, @max_retry_delay)

  defp send_updates(updates, bot) do
    Enum.map(updates, &GenServer.call(bot, {:update, &1}))
  end

  defp next_pid(actual, []), do: actual

  defp next_pid(actual, updates) do
    updates
    |> Stream.map(&(&1.update_id + 1))
    |> Enum.reduce(actual, &max(&1, &2))
  end
end
