import Config

config :ex_gram, adapter: ExGram.Adapter.Req, json_engine: Jason

# stdout is reserved for the single JSON object each command prints
config :logger, :default_handler,
  config: %{type: :standard_error},
  formatter: {Lab.LogFormatter, %{single_line: false}}
