defmodule EchoBot do
  use ExGram.Bot, name: :echo_bot

  command("start")

  def handle({:command, :start, _}, cnt), do: answer(cnt, "hello from the test bot")
  def handle({:text, text, _}, cnt), do: answer(cnt, "echo: " <> text)
  def handle(_, cnt), do: cnt
end
