defmodule Lab.CLI do
  @moduledoc false
  # Each command prints exactly one JSON object on stdout; exit status is non-zero on error.

  alias Lab.{Env, Evidence}

  @doctor "run lab/bin/doctor"

  def main(argv) do
    {result, code} =
      try do
        # Inside the boundary: opening the run directory can fail (an unwritable LAB_RUNS),
        # and the caller is promised one JSON object either way.
        Lab.start()
        {{:ok, run(argv)}, 0}
      catch
        :throw, {:doctor, data, code} -> {{:ok, data}, code}
        :throw, {:error, msg} -> {{:error, msg}, 1}
        kind, reason -> {{:error, %{type: "exception", message: Exception.format_banner(kind, reason)}}, 1}
      end

    {result, code} = normalize(result, code)

    # The command has already run, so a failure to write the evidence is reported beside its
    # result instead of replacing the one JSON object with a stack trace.
    evidence_error =
      if Evidence.run_dir() do
        try do
          Lab.finish()
          nil
        rescue
          e -> Exception.format_banner(:error, e)
        end
      end

    # A failed evidence write turns a successful run into a non-zero exit, data kept.
    code = if evidence_error && code == 0, do: 1, else: code

    out =
      case result do
        {:ok, data} -> %{ok: code == 0, data: data}
        {:error, e} -> %{ok: false, error: e}
      end

    out = Map.merge(out, %{evidence: Evidence.run_dir(), lib: Evidence.lib()})
    out = if evidence_error, do: Map.put(out, :evidence_error, evidence_error), else: out
    IO.puts(out |> Evidence.plain() |> Env.redact_term() |> Jason.encode!())
    System.halt(code)
  end

  defp normalize({:ok, {:error, e}}, _), do: {{:error, style(e)}, 1}
  defp normalize({:ok, {:ok, v}}, c), do: {{:ok, v}, c}
  defp normalize({:error, e}, c), do: {{:error, style(e)}, c}
  defp normalize(r, c), do: {r, c}

  # Errors read like tglab's: type and message, plus a fix when the cause is the lab setup.
  defp style(%{type: _} = e), do: e

  defp style(%{code: 401}),
    do: %{type: "credentials", message: "Telegram rejected the bot token (401 Unauthorized)", fix: @doctor}

  defp style(%{code: code, message: m}), do: %{type: "telegram_error", code: code, message: m}
  defp style(m) when is_binary(m), do: %{type: "error", message: m}
  defp style(:timeout), do: %{type: "timeout", message: "no matching update before the deadline"}
  defp style(e), do: %{type: "error", message: inspect(e)}

  defp run(["methods" | rest]) do
    sub = List.first(rest, "")
    for {name, arities} <- api_functions(), String.contains?(name, sub), do: "#{name}(#{Enum.min(arities)} args, opts)"
  end

  defp run(["call", who, fname | rest]) when who in ["test", "secretary"] do
    {args, opts} =
      case rest do
        [] -> {[], %{}}
        [a] -> {Jason.decode!(a), %{}}
        [a, o] -> {Jason.decode!(a), Jason.decode!(o)}
      end

    {args, opts} = {models(args), models(opts)}

    unless is_list(args) and is_map(opts), do: throw({:error, "args must be a JSON list, opts a JSON map"})
    call(String.to_atom(who), fname, args, opts)
  end

  defp run(["say", text]), do: Lab.say(text)

  defp run(["wait" | rest]) do
    secs = rest |> List.first("15") |> String.to_integer()
    Lab.wait_reply(secs * 1000)
  end

  defp run(["doctor" | rest]) do
    {data, code} = Lab.Doctor.run(rest)
    throw({:doctor, data, code})
  end

  defp run(["drain"]), do: Lab.drain()

  defp run(["run", script]) do
    Code.eval_string("import Lab\n" <> File.read!(path(script)), [], file: path(script))
    |> elem(0)
  end

  defp run(["bot", file, mod | rest]) do
    {secs, allowed} = bot_opts(rest, {60, nil})

    with {:error, e} <- ExGram.get_me(Lab.as(:test)), do: throw({:error, e})
    module = Module.concat([mod])
    Code.compile_file(path(file))
    Lab.note("starting #{inspect(module)} as the test bot for #{secs}s, allowed_updates: #{inspect(allowed)}")
    polling_opts = [delete_webhook: false] ++ if(allowed, do: [allowed_updates: allowed], else: [])
    opts = [method: {:polling, polling_opts}, token: Env.token(:test)]
    {:ok, _} = module.start_link(opts)
    Process.sleep(secs * 1000)
    "ran #{inspect(module)} for #{secs}s"
  end

  defp run(_), do: {:error, "usage: lab [--lib master|path] methods|call|say|wait|drain|run|bot|doctor ..."}

  # {"_model": "InlineKeyboardButton", ...} becomes the ExGram.Model struct, since the API checks struct types
  defp models(%{"_model" => name} = m) do
    fields = for {k, v} <- Map.delete(m, "_model"), do: {String.to_atom(k), models(v)}
    struct!(Module.concat(ExGram.Model, name), fields)
  end

  defp models(m) when is_map(m), do: Map.new(m, fn {k, v} -> {k, models(v)} end)
  defp models(l) when is_list(l), do: Enum.map(l, &models/1)
  defp models(v), do: v

  defp bot_opts(["--for", s | rest], {_, a}), do: bot_opts(rest, {String.to_integer(s), a})
  defp bot_opts(["--allowed", l | rest], {s, _}), do: bot_opts(rest, {s, String.split(l, ",")})
  defp bot_opts(_, acc), do: acc

  defp path(p), do: Path.expand(p, System.get_env("LAB_PWD", "."))

  defp api_functions do
    ExGram.__info__(:functions)
    |> Enum.map(fn {n, a} -> {Atom.to_string(n), a} end)
    |> Enum.reject(fn {n, _} ->
      String.ends_with?(n, "!") or String.starts_with?(n, "_") or
        n in ~w(start_link init child_spec test_environment? reload_engine)
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort()
  end

  defp call(who, fname, args, opts) do
    name = Macro.underscore(fname)
    table = Map.new(api_functions())

    case table do
      %{^name => arities} ->
        unless length(args) == Enum.min(arities),
          do:
            throw(
              {:error, "#{name} takes #{Enum.min(arities)} positional args (plus an opts map), got #{length(args)}"}
            )

        o = for {k, v} <- opts, do: {String.to_atom(k), v}
        apply(ExGram, String.to_atom(name), args ++ [o ++ Lab.as(who)])

      _ ->
        close = table |> Map.keys() |> Enum.sort_by(&(-String.jaro_distance(&1, name))) |> Enum.take(5)
        throw({:error, "unknown function #{fname}; similar: #{Enum.join(close, ", ")}"})
    end
  end
end
