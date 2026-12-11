defmodule Lab.Env do
  @moduledoc false

  @keys ~w(TEST_BOT_TOKEN TEST_SECRETARY_BOT_TOKEN TEST_API_ID TEST_API_HASH)
  @doctor "run lab/bin/doctor"

  @doc "The env file in use: LAB_ENV_FILE (relative paths from the repo root), else the root .env."
  def file do
    case System.get_env("LAB_ENV_FILE") do
      nil -> Path.join(System.get_env("LAB_ROOT", ".."), ".env")
      path -> Path.expand(path, System.get_env("LAB_ROOT", ".."))
    end
  end

  @doc "Loads KEY=VALUE lines of the env file into the process env (existing values win). `{:error, :missing}` if absent."
  def load(path \\ file()) do
    with {:ok, text} <- File.read(path) do
      for line <- String.split(text, "\n"),
          [k, v] <- [String.split(String.trim(line), "=", parts: 2)],
          not String.starts_with?(k, "#") do
        v = v |> String.trim() |> String.trim("\"") |> String.trim("'")
        k = String.trim(k)
        if System.get_env(k) in [nil, ""], do: System.put_env(k, v)
      end

      :ok
    else
      _ -> {:error, :missing}
    end
  end

  def key(:test), do: "TEST_BOT_TOKEN"
  def key(:secretary), do: "TEST_SECRETARY_BOT_TOKEN"

  @doc "Token of a bot, or a thrown JSON-style error pointing at the doctor."
  def token(who) do
    k = key(who)

    case System.get_env(k) do
      v when v in [nil, ""] ->
        throw({:error, %{type: "credentials", message: "#{k} is missing or empty in #{file()}", fix: @doctor}})

      v ->
        v
    end
  end

  @doc "Every secret value currently set, longest first."
  def secrets do
    @keys
    |> Enum.map(&System.get_env/1)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.sort_by(&(-String.length(&1)))
  end

  @doc "Replaces every secret value in a string."
  def redact(string) when is_binary(string) do
    string = Enum.reduce(secrets(), string, &String.replace(&2, &1, "[REDACTED]"))
    # Any bot token shape, for tokens that are not in the environment (a typo, another bot).
    Regex.replace(~r/\b\d{6,}:[A-Za-z0-9_-]{30,}/, string, "[REDACTED]")
  end

  @doc """
  Replaces every secret value in every string of a term, before it is JSON encoded.

  Redacting the encoded text instead can land a replacement inside a number, turning the
  line into invalid JSON (`"offset":[REDACTED]`) that the evidence reader then rejects.
  """
  def redact_term(term) when is_map(term),
    do: Map.new(term, fn {k, v} -> {redact_term(k), redact_term(v)} end)

  def redact_term(term) when is_list(term), do: Enum.map(term, &redact_term/1)
  def redact_term(term) when is_binary(term), do: redact(term)
  def redact_term(term), do: term
end
