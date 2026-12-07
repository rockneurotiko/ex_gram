defmodule ButtonBot do
  use ExGram.Bot, name: :button_bot

  command("start")

  def handle({:command, :start, _}, cnt) do
    markup = %ExGram.Model.InlineKeyboardMarkup{
      inline_keyboard: [[%ExGram.Model.InlineKeyboardButton{text: "Press me", callback_data: "pressed"}]]
    }

    answer(cnt, "pick one", reply_markup: markup)
  end

  def handle({:callback_query, %{data: "pressed"} = cb}, cnt) do
    cnt
    |> answer_callback(cb, text: "got it")
    |> edit(:inline, "button was pressed")
  end

  def handle(_, cnt), do: cnt
end
