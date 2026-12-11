defmodule ChannelBot do
  @moduledoc false
  use ExGram.Bot, name: :channel_bot

  # Commands come from the private chat and carry the channel id as their argument:
  # a channel has no one to type commands into.
  command("cpost")
  command("cphoto")
  command("cedit")
  command("cdel")
  command("cinfo")
  command("cforward")
  command("cclean")

  # Commands come from the private chat and carry the channel id as their argument:
  # a channel has no one to type commands into. Only the owner drives them: the bot polls
  # as itself, so anyone can message it and these run with its administrator rights.
  def handle({:command, command, msg}, cnt) do
    if owner?(msg), do: run(command, msg, cnt), else: answer(cnt, "refused")
  end

  def handle({:update, %{channel_post: %{} = p}}, cnt) do
    Lab.note(
      "channel_post id=#{p.message_id} chat_type=#{p.chat.type} text=#{inspect(p.text)} from=#{inspect(p.from)} sender_chat=#{p.sender_chat && p.sender_chat.id}"
    )

    cnt
  end

  def handle({:update, %{edited_channel_post: %{} = p}}, cnt) do
    Lab.note("edited_channel_post id=#{p.message_id} text=#{inspect(p.text)}")
    cnt
  end

  def handle(_, cnt), do: cnt

  defp run(:cpost, msg, cnt) do
    r = ExGram.send_message(chan(msg), "channel post one", bot: bot_name(cnt))
    report(cnt, "cpost", r)
  end

  defp run(:cphoto, msg, cnt) do
    r =
      ExGram.send_photo(chan(msg), {:file_content, png(), "pixel.png"},
        caption: "channel photo",
        bot: bot_name(cnt)
      )

    report(cnt, "cphoto", r)
  end

  defp run(:cedit, msg, cnt) do
    {:ok, m} = ExGram.send_message(chan(msg), "before edit", bot: bot_name(cnt))
    Process.sleep(1200)

    r =
      ExGram.edit_message_text("after edit",
        chat_id: chan(msg),
        message_id: m.message_id,
        bot: bot_name(cnt)
      )

    report(cnt, "cedit", r)
  end

  defp run(:cdel, msg, cnt) do
    {:ok, m} = ExGram.send_message(chan(msg), "channel to delete", bot: bot_name(cnt))
    Process.sleep(1200)
    r = ExGram.delete_message(chan(msg), m.message_id, bot: bot_name(cnt))
    Lab.note("cdel #{inspect(r)} id=#{m.message_id}")
    answer(cnt, "cdel #{inspect(r)}")
  end

  defp run(:cinfo, msg, cnt) do
    ch = chan(msg)
    chat = ExGram.get_chat(ch, bot: bot_name(cnt))
    count = ExGram.get_chat_member_count(ch, bot: bot_name(cnt))
    Lab.note("cinfo #{inspect(chat)} #{inspect(count)}")

    with {:ok, c} <- chat, {:ok, n} <- count do
      answer(cnt, "cinfo type=#{c.type} title=#{c.title} count=#{n}")
    else
      e -> answer(cnt, "cinfo ERR #{inspect(e)}")
    end
  end

  # private -> channel (forward and copy of the user's message), then channel -> private
  defp run(:cforward, msg, cnt) do
    ch = chan(msg)
    me = msg.chat.id
    b = [bot: bot_name(cnt)]
    {:ok, post} = ExGram.send_message(ch, "to forward from channel", b)
    f1 = ExGram.forward_message(ch, me, msg.message_id, b)
    c1 = ExGram.copy_message(ch, me, msg.message_id, b)
    f2 = ExGram.forward_message(me, ch, post.message_id, b)
    c2 = ExGram.copy_message(me, ch, post.message_id, b)

    Lab.note("cforward post=#{post.message_id} f1=#{inspect(f1)} c1=#{inspect(c1)} f2=#{inspect(f2)} c2=#{inspect(c2)}")

    answer(
      cnt,
      "cforward " <> Enum.map_join([f1, c1, f2, c2], " ", &mid/1)
    )
  end

  defp run(:cclean, msg, cnt) do
    [ch, ids] = String.split(msg.text, " ", parts: 2)
    ids = ids |> String.split(",", trim: true) |> Enum.map(&String.to_integer/1)
    r = ExGram.delete_messages(String.to_integer(ch), ids, bot: bot_name(cnt))
    Lab.note("cclean #{inspect(r)}")
    answer(cnt, "cclean #{inspect(r)}")
  end

  defp mid({:ok, %{message_id: i}}), do: to_string(i)
  defp mid(e), do: "ERR" <> inspect(e)

  defp chan(msg), do: msg.text |> String.split(" ") |> hd() |> String.to_integer()

  defp report(cnt, label, {:ok, m}) do
    Lab.note("#{label} ok id=#{m.message_id}")
    answer(cnt, "#{label} ok id=#{m.message_id}")
  end

  defp report(cnt, label, e), do: answer(cnt, "#{label} ERR #{inspect(e)}")

  defp bot_name(cnt), do: cnt.name

  # shortcut: the owner id is only known when a driver started the bot (harness.py exports
  # LAB_OWNER_ID); unset, blank or non-numeric fails closed. Set it by hand to run a bot by hand.
  defp owner?(%{from: %{id: id}}) when is_integer(id) do
    case System.get_env("LAB_OWNER_ID") do
      nil ->
        false

      owner ->
        case String.trim(owner) do
          "" ->
            false

          trimmed ->
            case Integer.parse(trimmed) do
              {owner_id, ""} -> owner_id == id
              _ -> false
            end
        end
    end
  end

  defp owner?(_msg), do: false

  defp png do
    Base.decode64!("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
  end
end
