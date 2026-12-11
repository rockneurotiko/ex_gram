defmodule ExGram.Token do
  @moduledoc """
  Helpers for working with bot tokens.

  This module provides the `fetch/1` function to retrieve bot tokens from various
  sources: explicit options, the bot registry, or application configuration.

  See `ExGram.Bot` for how tokens are registered during bot startup.
  """

  require Logger

  @registry Registry.ExGram

  @doc """
  Main logic to extract the token of the bot.

  The options can have the following keys:

    * `:token` - Explicit token to be used (ignores everything else)
    * `:bot` - Bot name (atom) to retrieve token from registry
    * `:registry` - Optional. Registry to extract the bot's token (default: `Registry.ExGram`)

  ## Examples

      ExGram.Token.fetch() # From config :ex_gram, :token

      ExGram.Token.fetch(token: "MyToken") # Explicit token

      ExGram.Token.fetch(bot: :my_bot) # From Registry.ExGram

      ExGram.Token.fetch(bot: :my_bot, registry: OtherRegistry)
  """
  @spec fetch(keyword) :: String.t() | nil
  def fetch(ops \\ []) when is_list(ops) do
    # A blank token counts as absent, so it falls through to the bot or config token
    # exactly as a nil token would instead of raising on the match below.
    token =
      case Keyword.get(ops, :token) do
        token when is_binary(token) -> if String.trim(token) == "", do: nil, else: token
        token -> token
      end

    case {token, Keyword.get(ops, :bot)} do
      {nil, nil} ->
        ExGram.Config.get(:ex_gram, :token)

      {nil, bot} ->
        fetch_registry_token(bot, ops)

      {token, _bot} ->
        token
    end
  end

  defp fetch_registry_token(bot, ops) do
    registry = Keyword.get(ops, :registry, @registry)

    case Registry.lookup(registry, bot) do
      [{_, token} | _] when is_binary(token) ->
        token

      [{_, _other} | _] ->
        Logger.warning(error_msg(:no_token, bot))
        nil

      _ ->
        Logger.warning(error_msg(:no_bot, bot))
        nil
    end
  end

  defp error_msg(:no_token, bot) do
    ~s(The bot \"#{inspect(bot)}\" does not have a token specified. Did you started the bot with the token?
      children = [
        # ...
        ExGram,
        {MyBot, [method: :polling, token: token]}
      ]
    )
  end

  defp error_msg(:no_bot, bot) do
    ~s(The bot \"#{inspect(bot)}\" is not registered. Make sure that this bot exists and is started.)
  end
end
