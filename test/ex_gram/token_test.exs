defmodule ExGram.TokenTest do
  # These tests rewrite the configured token, so they cannot run next to other tests.
  use ExUnit.Case, async: false

  @registry __MODULE__.Registry
  @bot :token_fetch_test_bot

  setup do
    configured = Application.get_env(:ex_gram, :token)
    Application.delete_env(:ex_gram, :token)

    on_exit(fn ->
      if configured do
        Application.put_env(:ex_gram, :token, configured)
      else
        Application.delete_env(:ex_gram, :token)
      end
    end)

    start_supervised!({Registry, keys: :unique, name: @registry})
    {:ok, _pid} = Registry.register(@registry, @bot, "BOT_TOKEN")

    :ok
  end

  test "a blank token with a bot falls through to the bot token" do
    assert ExGram.Token.fetch(token: "", bot: @bot, registry: @registry) == "BOT_TOKEN"
  end

  test "a whitespace token with a bot falls through to the bot token" do
    assert ExGram.Token.fetch(token: " \t\n", bot: @bot, registry: @registry) == "BOT_TOKEN"
  end

  test "a nil token with a bot uses the bot token" do
    assert ExGram.Token.fetch(token: nil, bot: @bot, registry: @registry) == "BOT_TOKEN"
  end

  test "an explicit token wins over the bot token" do
    assert ExGram.Token.fetch(token: "EXPLICIT_TOKEN", bot: @bot, registry: @registry) ==
             "EXPLICIT_TOKEN"
  end

  test "a blank token without a bot falls through to the configured token" do
    Application.put_env(:ex_gram, :token, "CONFIG_TOKEN")

    assert ExGram.Token.fetch(token: "  ") == "CONFIG_TOKEN"
  end
end
