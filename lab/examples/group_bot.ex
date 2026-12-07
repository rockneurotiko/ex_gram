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

  def handle({:command, :ping, _}, cnt), do: answer(cnt, "pong")

  def handle({:command, :info, msg}, cnt) do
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

  def handle({:command, :edit, msg}, cnt) do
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

  def handle({:command, :del, msg}, cnt) do
    {:ok, m} = ExGram.send_message(msg.chat.id, "to delete", bot: bot_name(cnt))
    Process.sleep(1200)
    r = ExGram.delete_message(msg.chat.id, m.message_id, bot: bot_name(cnt))
    Lab.note("delete #{inspect(r)}")
    cnt
  end

  def handle({:command, :pin, msg}, cnt) do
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

  def handle({:command, :unpin, msg}, cnt) do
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

  def handle({:command, :title, msg}, cnt) do
    id = msg.chat.id
    {:ok, orig} = ExGram.get_chat(id, bot: bot_name(cnt))
    r1 = ExGram.set_chat_title(id, "ExGram Tests (lab)", bot: bot_name(cnt))
    {:ok, mid} = ExGram.get_chat(id, bot: bot_name(cnt))
    r2 = ExGram.set_chat_title(id, orig.title, bot: bot_name(cnt))
    {:ok, back} = ExGram.get_chat(id, bot: bot_name(cnt))
    Lab.note("title #{inspect({r1, r2})} #{inspect({orig.title, mid.title, back.title})}")
    answer(cnt, "title ok=#{inspect({r1, r2})} mid=#{mid.title} back=#{back.title}")
  end

  def handle({:command, :desc, msg}, cnt) do
    id = msg.chat.id
    {:ok, orig} = ExGram.get_chat(id, bot: bot_name(cnt))
    r1 = ExGram.set_chat_description(id, description: "lab description", bot: bot_name(cnt))
    {:ok, mid} = ExGram.get_chat(id, bot: bot_name(cnt))
    r2 = ExGram.set_chat_description(id, description: orig.description || "", bot: bot_name(cnt))
    {:ok, back} = ExGram.get_chat(id, bot: bot_name(cnt))

    Lab.note("desc #{inspect({r1, r2})} #{inspect({orig.description, mid.description, back.description})}")

    answer(
      cnt,
      "desc ok=#{inspect({r1, r2})} mid=#{mid.description} restored=#{back.description == orig.description}"
    )
  end

  def handle({:command, :buttons, _}, cnt) do
    markup = %InlineKeyboardMarkup{
      inline_keyboard: [[%InlineKeyboardButton{text: "Go", callback_data: "go"}]]
    }

    answer(cnt, "group buttons", reply_markup: markup)
  end

  def handle({:command, :reply, msg}, cnt) do
    r =
      ExGram.send_message(msg.chat.id, "replying to you",
        reply_parameters: %ExGram.Model.ReplyParameters{message_id: msg.message_id},
        bot: bot_name(cnt)
      )

    Lab.note("reply #{inspect(r)}")
    cnt
  end

  def handle({:callback_query, %{data: "go"} = cb}, cnt) do
    cnt |> answer_callback(cb, text: "group press") |> edit(:inline, "pressed in group")
  end

  def handle({:update, %{my_chat_member: m}}, cnt) do
    Lab.note("my_chat_member #{m.old_chat_member.status} -> #{m.new_chat_member.status}")
    cnt
  end

  def handle({:update, %{chat_member: m}}, cnt) do
    Lab.note("chat_member #{m.old_chat_member.status} -> #{m.new_chat_member.status}")
    cnt
  end

  def handle({:text, t, _}, cnt), do: answer(cnt, "text: " <> t)
  def handle(_, cnt), do: cnt

  defp bot_name(cnt), do: cnt.name
end
