defmodule InlineBot do
  @moduledoc false
  use ExGram.Bot, name: :inline_bot

  alias ExGram.Model.InlineKeyboardButton
  alias ExGram.Model.InlineKeyboardMarkup
  alias ExGram.Model.InlineQueryResultArticle
  alias ExGram.Model.InlineQueryResultPhoto
  alias ExGram.Model.InlineQueryResultsButton
  alias ExGram.Model.InputTextMessageContent

  @photo "https://www.gstatic.com/webp/gallery/1.jpg"
  @thumb "https://www.gstatic.com/webp/gallery/1.jpg"

  def handle({:inline_query, %{query: "dsl"}}, cnt) do
    answer_inline_query(cnt, [article("d1", "Via DSL", "dsl text")], cache_time: 0)
  end

  def handle({:inline_query, %{query: q} = iq}, cnt) do
    {results, opts} = answer_for(q)
    r = ExGram.answer_inline_query(iq.id, results, [bot: bot_name(cnt)] ++ opts)
    Lab.note("answer_inline_query #{inspect(q)} -> #{inspect(r)}")
    cnt
  end

  def handle({:update, %{chosen_inline_result: c}}, cnt) do
    Lab.note(
      "chosen_inline_result id=#{c.result_id} query=#{inspect(c.query)} inline_message_id=#{inspect(c.inline_message_id)}"
    )

    cnt
  end

  def handle({:callback_query, %{data: "inl"} = cb}, cnt) do
    cnt |> answer_callback(cb, text: "inline press") |> edit(:inline, "edited from callback")
  end

  def handle(_, cnt), do: cnt

  defp bot_name(cnt), do: cnt.name

  defp article(id, title, text, extra \\ []) do
    struct!(
      InlineQueryResultArticle,
      [
        type: "article",
        id: id,
        title: title,
        description: "desc " <> id,
        input_message_content: %InputTextMessageContent{message_text: text}
      ] ++ extra
    )
  end

  defp answer_for("articles") do
    {[article("a1", "First", "text one"), article("a2", "Second", "<b>text two</b>")],
     [cache_time: 0, is_personal: true]}
  end

  defp answer_for("html") do
    content = %InputTextMessageContent{message_text: "<b>bold</b> and <i>it</i>", parse_mode: "HTML"}
    {[article("h1", "Html", "", input_message_content: content)], [cache_time: 0, is_personal: true]}
  end

  defp answer_for("photos") do
    {[
       %InlineQueryResultPhoto{
         type: "photo",
         id: "p1",
         photo_url: @photo,
         thumbnail_url: @thumb,
         title: "Photo",
         description: "a photo",
         caption: "photo caption"
       }
     ], [cache_time: 0, is_personal: true]}
  end

  defp answer_for("mixed") do
    {[
       article("m1", "Article", "mixed article"),
       %InlineQueryResultPhoto{type: "photo", id: "m2", photo_url: @photo, thumbnail_url: @thumb, title: "Photo"}
     ], [cache_time: 0, is_personal: true]}
  end

  defp answer_for("buttons") do
    markup = %InlineKeyboardMarkup{
      inline_keyboard: [[%InlineKeyboardButton{text: "Press", callback_data: "inl"}]]
    }

    {[article("b1", "With button", "has a button", reply_markup: markup)], [cache_time: 0, is_personal: true]}
  end

  defp answer_for("empty") do
    {[],
     [
       cache_time: 0,
       is_personal: true,
       button: %InlineQueryResultsButton{text: "Open the bot", start_parameter: "from_inline"}
     ]}
  end

  defp answer_for("paged") do
    {[article("g1", "Page one", "page one")], [cache_time: 0, is_personal: true, next_offset: "2"]}
  end

  defp answer_for(_), do: {[article("x1", "Fallback", "fallback")], [cache_time: 0]}
end
