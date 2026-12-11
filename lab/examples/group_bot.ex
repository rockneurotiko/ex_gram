defmodule GroupBot do
  @moduledoc false
  use ExGram.Bot, name: :group_bot

  alias ExGram.Model.InlineKeyboardButton
  alias ExGram.Model.InlineKeyboardMarkup

  middleware(ExGram.Middleware.IgnoreUsername)

  command("ping")
  command("info")
  command("edit")
  command("del")
  command("pin")
  command("unpin")
  command("title")
  command("desc")
  command("buttons")
  command("reply")

  # Only the owner drives commands: the bot polls as itself, so anyone in the group can
  # message it and these run with its administrator rights.
  def handle({:command, command, msg}, cnt) do
    if owner?(msg), do: run(command, msg, cnt), else: answer(cnt, "refused")
  end

  def handle({:callback_query, %{data: "go"} = cb}, cnt) do
    cnt |> answer_callback(cb, text: "group press") |> edit(:inline, "pressed in group")
  end

  def handle({:update, %{my_chat_member: %{} = m}}, cnt) do
    Lab.note("my_chat_member #{m.old_chat_member.status} -> #{m.new_chat_member.status}")
    cnt
  end

  def handle({:update, %{chat_member: %{} = m}}, cnt) do
    Lab.note("chat_member #{m.old_chat_member.status} -> #{m.new_chat_member.status}")
    cnt
  end

  def handle({:text, t, _}, cnt), do: answer(cnt, "text: " <> t)
  def handle(_, cnt), do: cnt

  defp run(:ping, _msg, cnt), do: answer(cnt, "pong")

  defp run(:info, msg, cnt) do
    id = msg.chat.id
    {:ok, me} = ExGram.get_me(bot: bot_name(cnt))
    chat = ExGram.get_chat(id, bot: bot_name(cnt))
    member = ExGram.get_chat_member(id, me.id, bot: bot_name(cnt))
    count = ExGram.get_chat_member_count(id, bot: bot_name(cnt))
    admins = ExGram.get_chat_administrators(id, bot: bot_name(cnt))

    Lab.note("info chat=#{inspect(chat)} member=#{inspect(member)} count=#{inspect(count)} admins=#{inspect(admins)}")

    with {:ok, c} <- chat, {:ok, m} <- member, {:ok, n} <- count, {:ok, a} <- admins do
      answer(
        cnt,
        "info type=#{c.type} title=#{c.title} status=#{m.status} count=#{n} admins=#{length(a)}"
      )
    else
      e -> answer(cnt, "info ERR #{inspect(e)}")
    end
  end

  defp run(:edit, msg, cnt) do
    {:ok, m} = ExGram.send_message(msg.chat.id, "before", bot: bot_name(cnt))
    Process.sleep(1200)

    r =
      ExGram.edit_message_text("after",
        chat_id: msg.chat.id,
        message_id: m.message_id,
        bot: bot_name(cnt)
      )

    Lab.note("edit #{inspect(r)}")
    cnt
  end

  defp run(:del, msg, cnt) do
    {:ok, m} = ExGram.send_message(msg.chat.id, "to delete", bot: bot_name(cnt))
    Process.sleep(1200)
    r = ExGram.delete_message(msg.chat.id, m.message_id, bot: bot_name(cnt))
    Lab.note("delete #{inspect(r)}")
    cnt
  end

  defp run(:pin, msg, cnt) do
    {:ok, m} = ExGram.send_message(msg.chat.id, "pin me", bot: bot_name(cnt))

    r =
      ExGram.pin_chat_message(msg.chat.id, m.message_id,
        disable_notification: true,
        bot: bot_name(cnt)
      )

    Lab.note("pin #{inspect(r)} message_id=#{m.message_id}")
    {:ok, chat} = ExGram.get_chat(msg.chat.id, bot: bot_name(cnt))
    pinned = chat.pinned_message && chat.pinned_message.message_id
    answer(cnt, "pinned=#{inspect(pinned == m.message_id)} id=#{m.message_id}")
  end

  defp run(:unpin, msg, cnt) do
    {:ok, chat} = ExGram.get_chat(msg.chat.id, bot: bot_name(cnt))

    r =
      case chat.pinned_message do
        nil -> :nothing_pinned
        p -> ExGram.unpin_chat_message(msg.chat.id, message_id: p.message_id, bot: bot_name(cnt))
      end

    Lab.note("unpin #{inspect(r)}")
    {:ok, chat2} = ExGram.get_chat(msg.chat.id, bot: bot_name(cnt))
    answer(cnt, "unpinned=#{inspect(is_nil(chat2.pinned_message))}")
  end

  defp run(:title, msg, cnt) do
    id = msg.chat.id
    {:ok, orig} = ExGram.get_chat(id, bot: bot_name(cnt))

    # The original value comes back even when the read between the two writes fails.
    {r1, mid} =
      try do
        r1 = ExGram.set_chat_title(id, "ExGram Tests (lab)", bot: bot_name(cnt))
        {:ok, chat} = ExGram.get_chat(id, bot: bot_name(cnt))
        {r1, chat.title}
      after
        Lab.note("title restore #{inspect(ExGram.set_chat_title(id, orig.title, bot: bot_name(cnt)))}")
      end

    {:ok, back} = ExGram.get_chat(id, bot: bot_name(cnt))
    Lab.note("title #{inspect(r1)} #{inspect({orig.title, mid, back.title})}")
    answer(cnt, "title ok=#{inspect(r1)} mid=#{mid} back=#{back.title}")
  end

  defp run(:desc, msg, cnt) do
    id = msg.chat.id
    {:ok, orig} = ExGram.get_chat(id, bot: bot_name(cnt))

    {r1, mid} =
      try do
        r1 = ExGram.set_chat_description(id, description: "lab description", bot: bot_name(cnt))
        {:ok, chat} = ExGram.get_chat(id, bot: bot_name(cnt))
        {r1, chat.description}
      after
        Lab.note(
          "desc restore #{inspect(ExGram.set_chat_description(id, description: orig.description || "", bot: bot_name(cnt)))}"
        )
      end

    {:ok, back} = ExGram.get_chat(id, bot: bot_name(cnt))

    Lab.note("desc #{inspect(r1)} #{inspect({orig.description, mid, back.description})}")

    answer(
      cnt,
      "desc ok=#{inspect(r1)} mid=#{mid} restored=#{back.description == orig.description}"
    )
  end

  defp run(:buttons, _msg, cnt) do
    markup = %InlineKeyboardMarkup{
      inline_keyboard: [[%InlineKeyboardButton{text: "Go", callback_data: "go"}]]
    }

    answer(cnt, "group buttons", reply_markup: markup)
  end

  defp run(:reply, msg, cnt) do
    r =
      ExGram.send_message(msg.chat.id, "replying to you",
        reply_parameters: %ExGram.Model.ReplyParameters{message_id: msg.message_id},
        bot: bot_name(cnt)
      )

    Lab.note("reply #{inspect(r)}")
    cnt
  end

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
end
