defmodule Lab.Env do
  @moduledoc false

  @keys ~w(TEST_BOT_TOKEN TEST_SECRETARY_BOT_TOKEN TEST_API_ID TEST_API_HASH)
  @doctor "run lab/bin/doctor"

  @doc "The env file in use: LAB_ENV_FILE, else the root .env."
  def file, do: System.get_env("LAB_ENV_FILE") || Path.join(System.get_env("LAB_ROOT", ".."), ".env")

  @doc "Loads KEY=VALUE lines of the env file into the process env (existing values win). `{:error, :missing}` if absent."
  def load(path \\ file()) do
    with {:ok, text} <- File.read(path) do
      for line <- String.split(text, "\n"),
          [k, v] <- [String.split(String.trim(line), "=", parts: 2)],
          not String.starts_with?(k, "#") do
        v = v |> String.trim() |> String.trim("\"") |> String.trim("'")
        if System.get_env(k) in [nil, ""], do: System.put_env(String.trim(k), v)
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
end
