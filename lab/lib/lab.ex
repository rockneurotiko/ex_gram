defmodule Lab do
  @moduledoc """
  Helpers to exercise ExGram against real Telegram. The test bot is the bot
  under test; the secretary is a business bot that talks to it as the owner.
  """

  alias Lab.{Evidence, Env}

  @updates ~w(business_message business_connection edited_business_message deleted_business_messages)

  @doc "Loads the env file (LAB_ENV_FILE or the root .env), configures ExGram and opens a run (idempotent)."
  def start do
    if Evidence.run_dir() do
      :ok
    else
      Env.load()
      {:ok, _} = Application.ensure_all_started(:req)
      {:ok, _} = Application.ensure_all_started(:telemetry)
      Application.put_env(:ex_gram, :adapter, ExGram.Adapter.Req)
      Application.put_env(:ex_gram, :token, nil)
      with {:error, {:already_started, _}} <- ExGram.start_link(), do: :ok
      Evidence.open()
    end
  end

  @doc "Token options for an ExGram call. Also tags the evidence with the actor."
  def as(actor) when actor in [:test, :secretary] do
    Process.put(:lab_actor, actor)
    [token: Env.token(actor)]
  end

  @doc "Adds a human note to the evidence."
  def note(text), do: Evidence.log(%{kind: "note", text: text})

  @doc "Writes summary.txt for the run and returns the run directory."
  def finish, do: Evidence.finish()

  @doc "Business connection id of the secretary, cached under .state."
  def connection_id do
    case File.read(cache_path()) do
      {:ok, id} when id != "" ->
        String.trim(id)

      _ ->
        find_connection()
        String.trim(File.read!(cache_path()))
    end
  end

  defp find_connection do
    {:ok, ups} = ExGram.get_updates([timeout: 0, allowed_updates: @updates] ++ as(:secretary))
    ack(:secretary, ups)

    unless File.exists?(cache_path()),
      do:
        throw(
          {:error,
           %{
             type: "business_connection",
             message: "no business connection id cached and none pending",
             fix: "run lab/bin/doctor; the human must connect the secretary in Telegram Settings > Chat Automation"
           }}
        )
  end

  # Confirmed updates are gone for good, so keep the connection id whenever one passes by.
  defp remember_connection(ups) do
    id = Enum.find_value(ups, &connection_of/1)
    if id, do: File.write!(cache_path(), id)
  end

  defp connection_of(%{business_connection: %{id: id}}), do: id
  defp connection_of(%{business_message: %{business_connection_id: id}}) when is_binary(id), do: id
  defp connection_of(_), do: nil

  defp cache_path, do: Path.join(System.get_env("LAB_STATE", ".state"), "business_connection_id")

  @doc "Sends a message as the owner to the test bot. Accepts text or an opts map/keyword."
  def say(text) when is_binary(text), do: say(text: text)

  def say(opts) do
    opts = Map.new(opts)
    {text, rest} = Map.pop!(opts, :text)
    # put_new_lazy: an explicit id must not trigger a discovery round trip to Telegram.
    rest = Map.put_new_lazy(rest, :business_connection_id, &connection_id/0)
    ExGram.send_message(test_id(), text, Keyword.new(rest) ++ as(:secretary))
  end

  @doc "Long-polls the secretary for the next business_message from the test bot."
  def wait_reply(timeout_ms \\ 15_000) do
    deadline = System.monotonic_time(:millisecond) + timeout_ms
    do_wait(deadline)
  end

  defp do_wait(deadline) do
    left = deadline - System.monotonic_time(:millisecond)

    if left <= 0 do
      {:error, :timeout}
    else
      secs = max(div(left, 1000), 1)

      case ExGram.get_updates(
             [timeout: min(secs, 10), allowed_updates: @updates] ++
               as(:secretary)
           ) do
        {:ok, ups} ->
          case Enum.find(ups, &reply_from_test?/1) do
            nil ->
              with :ok <- ack(:secretary, ups), do: do_wait(deadline)

            update ->
              # Confirm only up to the reply that is returned: a second reply in the same
              # batch must survive for the next wait. Ack before returning, so an
              # unconfirmed reply is not handed back by the next wait. A definite API
              # rejection (an error struct with an integer code) is returned as the
              # error; a transport or otherwise ambiguous ack failure still returns
              # the reply already held, accepting a possible duplicate next time.
              case ack(:secretary, ups, update.update_id) do
                :ok -> {:ok, update.business_message}
                {:error, %ExGram.Error{code: code} = e} when is_integer(code) -> {:error, e}
                {:error, _} -> {:ok, update.business_message}
              end
          end

        {:error, _} = e ->
          e
      end
    end
  end

  defp reply_from_test?(%{business_message: %{from: %{id: id}}}), do: id == test_id()
  defp reply_from_test?(_), do: false

  @doc "Drops pending updates on both bots."
  def drain do
    for who <- [:test, :secretary], do: with({:error, e} <- drain(who), do: throw({:error, e}))
    :ok
  end

  @doc "Drops pending updates of one bot and resets its update subscription. Returns `{:ok, :ok}` or the API error."
  def drain(who) do
    # An empty list restores Telegram's default subscription, which it otherwise remembers per bot:
    # restricting the test bot here would silently stop its callback queries.
    allowed = if who == :secretary, do: @updates ++ ["message"], else: []
    # offset: -1 forgets the updates it does not return, and a pending business_connection can
    # hold the only copy of the connection id, so it is cached first. A failed caching step
    # stops here: the negative offset would confirm that update away without a copy.

    with :ok <- remember(who),
         {:ok, ups} <- ExGram.get_updates([offset: -1, timeout: 0, allowed_updates: allowed] ++ as(who)),
         :ok <- ack(who, ups) do
      {:ok, :ok}
    end
  end

  @doc "Cached business connection id, or nil. Never calls the API."
  def cached_connection_id do
    case File.read(cache_path()) do
      {:ok, id} when id != "" -> String.trim(id)
      _ -> nil
    end
  end

  defp ack(who, ups, upto \\ nil)

  defp ack(_who, [], _upto), do: :ok

  defp ack(who, ups, upto) do
    if who == :secretary, do: remember_connection(ups)
    last = upto || Enum.max(Enum.map(ups, & &1.update_id))
    # confirms everything up to `last` so the rest is delivered again
    case ExGram.get_updates([offset: last + 1, timeout: 0, limit: 1] ++ as(who)) do
      {:ok, _} -> :ok
      {:error, _} = e -> e
    end
  end

  defp remember(:secretary), do: remember_batches(nil)

  # Page through the pending queue before drain/1 forgets it with offset: -1: one
  # batch holds at most 100 updates, and the business_connection update can sit
  # past the first batch. ack/2 caches any connection in a batch before it
  # confirms that batch, so paging only ever confirms updates already scanned.
  defp remember_batches(offset) do
    opts = [timeout: 0, limit: 100, allowed_updates: @updates] ++ as(:secretary)
    opts = if offset, do: Keyword.put(opts, :offset, offset), else: opts

    case ExGram.get_updates(opts) do
      {:ok, []} ->
        :ok

      {:ok, ups} ->
        with :ok <- ack(:secretary, ups) do
          remember_batches(Enum.max(Enum.map(ups, & &1.update_id)) + 1)
        end

      {:error, _} = e ->
        e
    end
  end

  defp remember(_), do: :ok

  @doc "The test bot's user id (from its token prefix)."
  def test_id, do: Env.token(:test) |> String.split(":") |> hd() |> String.to_integer()
end
