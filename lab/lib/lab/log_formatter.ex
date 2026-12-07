defmodule Lab.LogFormatter do
  @moduledoc """
  Logger formatter that redacts secrets from every log line, crash reports included.

  A crashed poller or GenServer prints its state, which holds the bot token, so the
  default handler formats through this module.
  """

  @spec format(:logger.log_event(), map()) :: iodata()
  def format(event, config) do
    event |> :logger_formatter.format(config) |> IO.iodata_to_binary() |> Lab.Env.redact()
  end
end
