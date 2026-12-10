import Config

# Tests never reach a real server: every call goes through the test adapter,
# and the base URL below is a closed loopback port, so even a call that
# explicitly resolves a shipped adapter (Req or Tesla) without overriding the
# base URL first can only refuse the connection locally. The shipped-adapter
# tests override it per test with their own loopback server.
config :ex_gram,
  token: "TOKEN",
  adapter: ExGram.Adapter.Test,
  updates: ExGram.Updates.Test,
  base_url: "http://127.0.0.1:1"
