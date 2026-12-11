defmodule Lab.LogFormatter do
  @moduledoc """
  Logger formatter that redacts secrets from every log line, crash reports included.

  A crashed poller or GenServer prints its state, which holds the bot token, so the
  default handler formats through this module.
  """

  @spec format(:logger.log_event(), map()) :: iodata()
  def format(event, config) do
    # characters_to_binary, not iodata_to_binary: the formatter returns chardata, and an
    # emoji or non-latin text makes iodata_to_binary raise, which drops the line to the
    # default formatter and skips the redaction.
    event
    |> :logger_formatter.format(config)
    |> :unicode.characters_to_binary()
    |> Lab.Env.redact()
  end
end
