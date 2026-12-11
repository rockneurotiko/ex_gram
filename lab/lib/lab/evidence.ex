defmodule Lab.Evidence do
  @moduledoc false
  # One directory per run: events.jsonl (one JSON object per line) and summary.txt.

  alias Lab.Env

  @key {__MODULE__, :run}

  def run_dir, do: with(%{dir: d} <- :persistent_term.get(@key, nil), do: d)

  def lib do
    path = System.get_env("LAB_EXGRAM_PATH", "..")
    {commit, _} = System.cmd("git", ["-C", path, "rev-parse", "--short", "HEAD"], stderr_to_stdout: true)
    {dirty, _} = System.cmd("git", ["-C", path, "status", "--porcelain", "--", "lib"], stderr_to_stdout: true)

    %{
      target: System.get_env("LAB_TARGET", "default"),
      commit: String.trim(commit) <> if(String.trim(dirty) == "", do: "", else: "+dirty")
    }
  end

  def open do
    # A suffix, not the clock alone: two commands started in the same second and target must
    # not share one directory, or their evidence interleaves.
    run_id =
      Calendar.strftime(DateTime.utc_now(), "%Y%m%dT%H%M%S") <>
        "-" <> System.get_env("LAB_TARGET", "default") <>
        "-" <> Base.encode16(:crypto.strong_rand_bytes(2), case: :lower)
    dir = Path.join(System.get_env("LAB_RUNS", "runs"), run_id) |> Path.expand()
    File.mkdir_p!(dir)
    :persistent_term.put(@key, %{dir: dir, id: run_id})

    :telemetry.attach_many(
      "lab-evidence",
      [[:ex_gram, :request, :stop], [:ex_gram, :request, :exception], [:ex_gram, :update, :start]],
      &__MODULE__.handle/4,
      nil
    )

    log(%{kind: "run_start", run_id: run_id, lib: lib()})
    :ok
  end

  def handle([:ex_gram, :request, :stop], m, meta, _) do
    result = meta.result
    actor = Process.get(:lab_actor) || :bot

    unless actor == :bot and meta.method == "getUpdates" and result == {:ok, []} do
      log(%{
        kind: "request",
        actor: actor,
        method: meta.method,
        args: meta.body,
        ok: match?({:ok, _}, result),
        result: summarize(result),
        duration_ms: System.convert_time_unit(m.duration, :native, :millisecond)
      })
    end
  end

  def handle([:ex_gram, :request, :exception], _m, meta, _) do
    log(%{kind: "request_exception", method: meta.method, args: meta.body, error: inspect(meta[:reason])})
  end

  def handle([:ex_gram, :update, :start], _m, meta, _) do
    log(%{kind: "update", bot: meta.bot, update: meta.update})
  end

  defp summarize({:ok, v}), do: v
  defp summarize({:error, e}), do: e

  @doc "Appends one event line, redacted."
  def log(event) do
    if dir = run_dir() do
      line =
        event
        |> Map.put(:ts, DateTime.to_iso8601(DateTime.utc_now()))
        |> plain()
        |> Env.redact_term()
        |> Jason.encode!()

      File.write!(Path.join(dir, "events.jsonl"), line <> "\n", [:append])
    end

    :ok
  end

  def finish do
    dir = run_dir()
    events = Path.join(dir, "events.jsonl") |> File.stream!() |> Enum.map(&Jason.decode!/1)

    steps =
      for e <- events, e["kind"] != "update" do
        case e["kind"] do
          "request" ->
            "#{e["ts"]} #{e["actor"]} #{e["method"]} #{if e["ok"], do: "ok", else: "ERROR"} #{e["duration_ms"]}ms"

          "run_start" ->
            "#{e["ts"]} run #{e["run_id"]} lib=#{e["lib"]["target"]}@#{e["lib"]["commit"]}"

          k ->
            "#{e["ts"]} #{k} #{e["text"] || e["error"] || ""}"
        end
      end

    File.write!(Path.join(dir, "summary.txt"), Env.redact(Enum.join(steps, "\n")) <> "\n")
    dir
  end

  @doc "Turns structs, tuples, atoms and pids into JSON-encodable plain data, dropping nils."
  def plain(%{__struct__: _} = s), do: s |> Map.from_struct() |> plain()
  def plain(m) when is_map(m), do: for({k, v} <- m, v != nil, into: %{}, do: {to_string(k), plain(v)})
  def plain(l) when is_list(l), do: Enum.map(l, &plain/1)
  def plain({:ok, v}), do: %{"ok" => plain(v)}
  def plain({:error, v}), do: %{"error" => plain(v)}
  def plain(t) when is_tuple(t), do: t |> Tuple.to_list() |> plain()
  # uploaded file contents are raw bytes; Jason would raise and telemetry would detach the handler
  def plain(v) when is_binary(v), do: if(String.valid?(v), do: v, else: "<#{byte_size(v)} bytes>")
  def plain(v) when is_number(v) or is_boolean(v) or is_nil(v), do: v
  def plain(v) when is_atom(v), do: Atom.to_string(v)
  def plain(v), do: inspect(v)
end
