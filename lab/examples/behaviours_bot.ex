defmodule BehavioursBot do
  use ExGram.Bot, name: :behaviours_bot

  alias ExGram.Model.{
    InlineKeyboardButton,
    InlineKeyboardMarkup,
    KeyboardButton,
    ReplyKeyboardMarkup,
    ReplyKeyboardRemove
  }

  command("kb")
  command("rm")
  command("html")
  command("md")
  command("photo")
  command("doc")
  command("poll")
  command("dice")
  command("edit")
  command("del")
  command("reply")
  command("action")

  def handle({:command, :kb, _}, cnt) do
    m = %ReplyKeyboardMarkup{
      keyboard: [[%KeyboardButton{text: "Yes"}, %KeyboardButton{text: "No"}]],
      resize_keyboard: true
    }

    answer(cnt, "reply keyboard", reply_markup: m)
  end

  def handle({:command, :rm, _}, cnt),
    do: answer(cnt, "removed", reply_markup: %ReplyKeyboardRemove{remove_keyboard: true})

  def handle({:command, :html, _}, cnt),
    do: answer(cnt, "<b>bold</b> <i>it</i> <code>c</code> <a href=\"https://example.com\">l</a>", parse_mode: "HTML")

  def handle({:command, :md, _}, cnt), do: answer(cnt, "*bold* _it_ `c`", parse_mode: "Markdown")

  def handle({:command, :photo, _}, cnt) do
    ExGram.send_photo(cnt.update.message.chat.id, {:file_content, png(), "pixel.png"},
      caption: "a pixel",
      bot: bot_name(cnt)
    )

    cnt
  end

  def handle({:command, :doc, _}, cnt) do
    ExGram.send_document(cnt.update.message.chat.id, {:file_content, "hello doc", "hello.txt"},
      caption: "a doc",
      bot: bot_name(cnt)
    )

    cnt
  end

  def handle({:command, :poll, _}, cnt) do
    ExGram.send_poll(
      cnt.update.message.chat.id,
      "Q?",
      [%ExGram.Model.InputPollOption{text: "A"}, %ExGram.Model.InputPollOption{text: "B"}],
      bot: bot_name(cnt)
    )

    cnt
  end

  def handle({:command, :dice, _}, cnt) do
    ExGram.send_dice(cnt.update.message.chat.id, bot: bot_name(cnt))
    cnt
  end

  def handle({:command, :edit, _}, cnt) do
    id = cnt.update.message.chat.id
    {:ok, m} = ExGram.send_message(id, "before", bot: bot_name(cnt))
    Process.sleep(1500)
    ExGram.edit_message_text("after", chat_id: id, message_id: m.message_id, bot: bot_name(cnt))
    cnt
  end

  def handle({:command, :del, _}, cnt) do
    id = cnt.update.message.chat.id
    {:ok, m} = ExGram.send_message(id, "going away", bot: bot_name(cnt))
    Process.sleep(1500)
    ExGram.delete_message(id, m.message_id, bot: bot_name(cnt))
    cnt
  end

  def handle({:command, :reply, _}, cnt),
    do:
      answer(cnt, "replying",
        reply_parameters: %ExGram.Model.ReplyParameters{message_id: cnt.update.message.message_id}
      )

  def handle({:command, :action, _}, cnt) do
    ExGram.send_chat_action(cnt.update.message.chat.id, "typing", bot: bot_name(cnt))
    answer(cnt, "typed")
  end

  def handle({:text, t, _}, cnt) when t in ["Yes", "No"], do: answer(cnt, "you chose " <> t)

  def handle({:message, %{photo: [_ | _] = ps}}, cnt) do
    p = List.last(ps)
    {:ok, f} = ExGram.get_file(p.file_id, bot: bot_name(cnt))
    answer(cnt, "photo #{p.width}x#{p.height} path=#{f.file_path}")
  end

  def handle({:message, %{document: %{file_name: n, file_id: fid}}}, cnt) do
    {:ok, f} = ExGram.get_file(fid, bot: bot_name(cnt))
    answer(cnt, "document #{n} size=#{f.file_size}")
  end

  def handle({:text, t, _}, cnt), do: answer(cnt, "echo: " <> t)
  def handle(_, cnt), do: cnt

  defp bot_name(cnt), do: cnt.name

  defp png do
    Base.decode64!("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
  end
end
