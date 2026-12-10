alias ExGram.Adapter.Test

# Start the ExGram supervisor (which starts the Registry)
{:ok, _} = ExGram.start_link()

# Start the NimbleOwnership server for ExGram.Adapter.Test
{:ok, _} = Test.start_link()

# Tests must never reach a real server. config/test.exs pins the test adapter
# and a closed loopback base URL; fail at boot if either pin is removed, so a
# missing stub raises inside the test adapter instead of dialling out.
if Application.get_env(:ex_gram, :adapter) != Test do
  raise "config/test.exs must set config :ex_gram, adapter: ExGram.Adapter.Test"
end

base_url = Application.get_env(:ex_gram, :base_url)

if !(is_binary(base_url) and String.starts_with?(base_url, "http://127.0.0.1:")) do
  raise "config/test.exs must set a loopback :ex_gram base_url, got: #{inspect(base_url)}"
end

ExUnit.start()
