# Needs a bot answering as the test bot (see examples/echo_bot.ex, `lab bot`).
drain()
{:ok, _} = say("/start")
{:ok, reply} = wait_reply(15_000)
note("test bot replied: #{reply.text}")
reply.text
