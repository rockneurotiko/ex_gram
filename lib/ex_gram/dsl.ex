defmodule ExGram.Dsl do
  @moduledoc """
  Mini DSL to build answers based on the context (`ExGram.Cnt`) easily.

  This module is automatically imported when using `ExGram.Bot`. Functions in this
  module allow you to build responses declaratively by chaining operations on the
  context. The responses are queued and executed after your handler returns.

  Every example is written inside a handler: `context` is the `ExGram.Cnt` that handler
  received, and a snippet that starts with `def` is the whole handler definition.

  See the [Sending Messages](sending-messages.md) guide for detailed usage examples.
  """

  alias ExGram.Cnt
  alias ExGram.Model.CallbackQuery
  alias ExGram.Model.Chat
  alias ExGram.Model.InlineKeyboardMarkup
  alias ExGram.Model.InlineQueryResult
  alias ExGram.Model.Message
  alias ExGram.Model.ReplyKeyboardMarkup
  alias ExGram.Model.Update
  alias ExGram.Responses
  alias ExGram.Responses.Answer
  alias ExGram.Responses.AnswerCallback
  alias ExGram.Responses.AnswerInlineQuery
  alias ExGram.Responses.DeleteMessage
  alias ExGram.Responses.EditInline
  alias ExGram.Responses.EditMarkup
  alias ExGram.Responses.SendDocument

  require Logger

  @doc """
  Queues a text message to the chat the update came from.

  ```elixir
  def handle({:command, "hello", _msg}, context) do
    answer(context, "Hello there!")
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec answer(Cnt.t(), String.t()) :: Cnt.t()
  def answer(cnt, text), do: answer(cnt, text, [])

  @doc """
  Queues a text message with `ExGram.send_message/3` options, as a parse mode or a
  keyboard, or to the chat of the given message instead of the update's chat.

  ```elixir
  answer(context, "*Done*", parse_mode: "Markdown")
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec answer(Cnt.t(), String.t(), keyword()) :: Cnt.t()
  @spec answer(Cnt.t(), Message.t(), String.t()) :: Cnt.t()
  def answer(cnt, text, ops) when is_binary(text) and is_list(ops) do
    Answer |> Responses.new(%{text: text, ops: ops}) |> add_answer(cnt)
  end

  def answer(cnt, m, text) when is_map(m) and is_binary(text), do: answer(cnt, m, text, [])

  @doc """
  Queues a text message to the chat of the given message, with `ExGram.send_message/3`
  options.

  ```elixir
  def handle({:command, "start", msg}, context) do
    answer(context, msg, "Welcome back!", disable_notification: true)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec answer(Cnt.t(), Message.t(), String.t(), keyword()) :: Cnt.t()
  def answer(cnt, m, text, ops) do
    Answer |> Responses.new(%{text: text, ops: ops}) |> Responses.set_msg(m) |> add_answer(cnt)
  end

  @doc """
  Queues an acknowledgment of the callback query behind `msg`, which stops the loading
  spinner on the pressed button. The message is the callback query, or its id, not the
  text to show.

  ```elixir
  def handle({:callback_query, query}, context) do
    answer_callback(context, query)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec answer_callback(Cnt.t(), Message.t()) :: Cnt.t()
  def answer_callback(cnt, msg), do: answer_callback(cnt, msg, [])

  @doc """
  Queues an acknowledgment of the callback query with `ExGram.answer_callback_query/2`
  options, such as the text shown to the user or an alert popup.

  ```elixir
  def handle({:callback_query, query}, context) do
    answer_callback(context, query, text: "Saved", show_alert: false)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec answer_callback(Cnt.t(), Message.t(), keyword()) :: Cnt.t()
  def answer_callback(cnt, msg, ops) do
    AnswerCallback |> Responses.new(%{ops: ops}) |> Responses.set_msg(msg) |> add_answer(cnt)
  end

  @doc """
  Queues an answer to the inline query with the given results.

  A result is a struct of a concrete type, as in the example. The parameter check that runs
  before the request is built takes only a struct where a union type such as
  `InlineQueryResult` is expected, so a plain map is rejected even when
  `ExGram.Cast.cast/2` would turn it into the right result, and the answer is recorded as
  `{:error, %ExGram.Error{}}` on the context instead of reaching the user.

  ```elixir
  def handle({:inline_query, %{query: query}}, context) do
    results = [
      %ExGram.Model.InlineQueryResultArticle{
        type: "article",
        id: "1",
        title: "You searched for \#{query}",
        input_message_content: %ExGram.Model.InputTextMessageContent{message_text: query}
      }
    ]

    answer_inline_query(context, results)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec answer_inline_query(Cnt.t(), [InlineQueryResult.t()]) :: Cnt.t()
  def answer_inline_query(cnt, articles), do: answer_inline_query(cnt, articles, [])

  @doc """
  Queues an answer to the inline query with `ExGram.answer_inline_query/3` options, as the
  cache time or a button switch. `results` holds the result structs built as in
  `answer_inline_query/2`.

  ```elixir
  answer_inline_query(context, results, cache_time: 300, is_personal: true)
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec answer_inline_query(Cnt.t(), [InlineQueryResult.t()], keyword()) :: Cnt.t()
  def answer_inline_query(cnt, articles, ops) do
    AnswerInlineQuery |> Responses.new(%{articles: articles, ops: ops}) |> add_answer(cnt)
  end

  # /3
  @doc """
  Queues an edit of the message that triggered the update: its text with `:inline`, or its
  inline keyboard with `:markup` and a `:reply_markup` option.

  ```elixir
  def handle({:callback_query, %{data: "refresh"}}, context) do
    edit(context, :inline, "Updated at \#{DateTime.utc_now()}")
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec edit(Cnt.t(), :inline, String.t()) :: Cnt.t()
  def edit(cnt, :inline, text) when is_binary(text), do: edit(cnt, :inline, text, [])

  @spec edit(Cnt.t(), :markup, keyword()) :: Cnt.t()
  def edit(cnt, :markup, ops) when is_list(ops) do
    EditMarkup |> Responses.new(%{ops: ops}) |> add_answer(cnt)
  end

  def edit(_cnt, type, _arg) when type not in [:inline, :markup] do
    invalid_edit_kind!(3, type)
  end

  # /4
  @doc """
  Queues an edit of the message that triggered the update with options, its text with
  `:inline`, or the inline keyboard of the message carried by the given update or
  callback query with `:markup`.

  ```elixir
  def handle({:callback_query, query}, context) do
    markup = create_inline_keyboard([[%{text: "Undo", callback_data: "undo"}]])
    edit(context, :markup, query, reply_markup: markup)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec edit(Cnt.t(), :inline, String.t(), keyword()) :: Cnt.t()
  def edit(cnt, :inline, text, ops) when is_binary(text) do
    EditInline |> Responses.new(%{text: text, ops: ops}) |> add_answer(cnt)
  end

  @spec edit(Cnt.t(), :markup, Message.t() | Update.t() | CallbackQuery.t(), keyword()) ::
          Cnt.t()
  def edit(cnt, :markup, m, ops) do
    EditMarkup |> Responses.new(%{ops: ops}) |> Responses.set_msg(m) |> add_answer(cnt)
  end

  def edit(_cnt, type, _arg, _ops) when type not in [:inline, :markup] do
    invalid_edit_kind!(4, type)
  end

  # /5
  @doc """
  Queues an edit of the message or inline message carried by the given update or callback
  query, its text with `:inline` and options, or its inline keyboard with `:markup`, where
  the text argument is ignored.

  ```elixir
  def handle({:callback_query, query}, context) do
    edit(context, :inline, query, "Corrected text", [])
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec edit(Cnt.t(), :inline, Message.t() | Update.t() | CallbackQuery.t(), String.t(), keyword()) ::
          Cnt.t()
  def edit(cnt, :inline, m, text, ops) do
    EditInline
    |> Responses.new(%{text: text, ops: ops})
    |> Responses.set_msg(m)
    |> add_answer(cnt)
  end

  @spec edit(Cnt.t(), :markup, Message.t() | Update.t() | CallbackQuery.t(), String.t(), keyword()) ::
          Cnt.t()
  def edit(cnt, :markup, m, _, ops) do
    edit(cnt, :markup, m, ops)
  end

  def edit(_cnt, type, _, _, _) do
    invalid_edit_kind!(5, type)
  end

  defp invalid_edit_kind!(arity, type) do
    raise %ExGram.Error{
      code: :invalid_dsl_args,
      message:
        "edit/#{arity} expects :inline or :markup as the second argument, got: " <>
          inspect(type, limit: 5, printable_limit: 50)
    }
  end

  @doc """
  Queues the deletion of the message that triggered the update.

  ```elixir
  def handle({:command, "cleanup", _msg}, context) do
    delete(context)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec delete(Cnt.t()) :: Cnt.t()
  def delete(cnt) do
    delete(cnt, extract_msg(cnt))
  end

  @doc """
  Queues the deletion of the given message, or returns the context unchanged when the
  message is `nil`.

  ```elixir
  def handle({:command, "cleanup", msg}, context) do
    delete(context, msg)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec delete(Cnt.t(), Message.t() | nil) :: Cnt.t()
  def delete(cnt, nil), do: cnt

  def delete(cnt, msg) do
    delete(cnt, msg, [])
  end

  @doc """
  Queues the deletion of the given message with `ExGram.delete_message/3` options, as
  deleting through another bot.

  ```elixir
  def handle({:command, "cleanup", msg}, context) do
    delete(context, msg, bot: :admin_bot)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec delete(Cnt.t(), Message.t(), keyword()) :: Cnt.t()
  def delete(cnt, msg, ops) do
    DeleteMessage |> Responses.new(%{ops: ops}) |> Responses.set_msg(msg) |> add_answer(cnt)
  end

  @doc """
  Queues a callback that runs with the result of the previous answer, receiving that
  result (`{:ok, value}` or `{:error, error}`) and the bot name; what it returns becomes
  the result.

  ```elixir
  def handle({:command, "pin", msg}, context) do
    context
    |> answer("Important announcement!")
    |> on_result(fn
      {:ok, %{message_id: msg_id}}, name ->
        ExGram.pin_chat_message(extract_id(msg), msg_id, bot: name)

      error, _name ->
        error
    end)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec on_result(Cnt.t(), (response :: any(), name :: atom() -> any())) :: Cnt.t()
  def on_result(cnt, func) when is_function(func, 2) do
    add_on_result(cnt, func)
  end

  defguardp is_file(file) when is_binary(file) or (is_tuple(file) and elem(file, 0) == :file)

  @doc """
  Queues a document to the chat the update came from. The document is a file id, a URL or
  `{:file, path}`.

  ```elixir
  answer_document(context, {:file, "/tmp/report.pdf"})
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec answer_document(Cnt.t(), ExGram.File.file()) :: Cnt.t()
  def answer_document(cnt, document), do: answer_document(cnt, document, [])

  @doc """
  Queues a document with `ExGram.send_document/3` options, as a caption, or to the chat
  of the given message instead of the update's chat.

  ```elixir
  answer_document(context, "BQACAgIAAxkBAAI", caption: "The report")
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec answer_document(Cnt.t(), ExGram.File.file(), keyword()) :: Cnt.t()
  @spec answer_document(Cnt.t(), Message.t(), ExGram.File.file()) :: Cnt.t()
  def answer_document(cnt, document, ops) when is_file(document) and is_list(ops) do
    SendDocument
    |> Responses.new(%{document: document, ops: ops})
    |> add_answer(cnt)
  end

  def answer_document(cnt, msg, document) when is_map(msg) and is_file(document),
    do: answer_document(cnt, msg, document, [])

  @doc """
  Queues a document to the chat of the given message, with `ExGram.send_document/3`
  options.

  ```elixir
  def handle({:command, "report", msg}, context) do
    answer_document(context, msg, {:file, "/tmp/report.pdf"}, caption: "Your copy")
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec answer_document(Cnt.t(), Message.t(), ExGram.File.file(), keyword()) :: Cnt.t()
  def answer_document(cnt, msg, document, ops) when is_map(msg) and is_file(document) do
    SendDocument
    |> Responses.new(%{document: document, ops: ops})
    |> Responses.set_msg(msg)
    |> add_answer(cnt)
  end

  @doc """
  Deprecated, use `create_inline_keyboard/0` instead.

  Builds an inline keyboard whose only row is empty.

  ```elixir
  markup = create_inline()
  answer(context, "Choose:", reply_markup: markup)
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  def create_inline, do: create_inline_keyboard([[]])

  @doc """
  Deprecated, use `create_inline_keyboard/1` instead.

  Builds an inline keyboard from rows of button maps.

  ```elixir
  markup = create_inline([[%{text: "Back", callback_data: "prev_page"}]])
  answer(context, "Page 2", reply_markup: markup)
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  def create_inline(data), do: create_inline_keyboard(data)

  @doc """
  Builds an empty inline keyboard, a markup with a single empty row.

  ```elixir
  markup = create_inline_keyboard()
  answer(context, "Choose:", reply_markup: markup)
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  def create_inline_keyboard, do: create_inline_keyboard([[]])

  @doc """
  Builds an inline keyboard from rows of button maps, where each inner list is one row.

  ```elixir
  markup =
    create_inline_keyboard([
      [%{text: "Yes", callback_data: "yes"}, %{text: "No", callback_data: "no"}],
      [%{text: "Docs", url: "https://hexdocs.pm/ex_gram"}]
    ])

  answer(context, "Continue?", reply_markup: markup)
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec create_inline_keyboard([[map() | keyword()]]) :: InlineKeyboardMarkup.t()
  def create_inline_keyboard(data) do
    ExGram.Cast.cast!(%{inline_keyboard: data}, InlineKeyboardMarkup)
  end

  @doc """
  Builds an empty reply keyboard, a markup with a single empty row.

  ```elixir
  markup = create_reply_keyboard()
  answer(context, "Pick one:", reply_markup: markup)
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  def create_reply_keyboard, do: create_reply_keyboard([[]], [])

  @doc """
  Builds a reply keyboard from rows of button maps, where each inner list is one row.

  ```elixir
  markup = create_reply_keyboard([[%{text: "Help"}, %{text: "Settings"}]])
  answer(context, "Pick one:", reply_markup: markup)
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  def create_reply_keyboard(data), do: create_reply_keyboard(data, [])

  @doc """
  Builds a reply keyboard from rows of button maps with
  `ExGram.Model.ReplyKeyboardMarkup` options, as resizing or a one-time keyboard.

  ```elixir
  markup =
    create_reply_keyboard([[%{text: "Help"}]],
      resize_keyboard: true,
      one_time_keyboard: true
    )

  answer(context, "Pick one:", reply_markup: markup)
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec create_reply_keyboard([[map() | keyword()]], keyword()) :: ReplyKeyboardMarkup.t()
  def create_reply_keyboard(data, opts) do
    opts = opts |> Map.new() |> Map.put(:keyboard, data)

    ExGram.Cast.cast!(opts, ReplyKeyboardMarkup)
  end

  @doc """
  Returns the chat id of an update or a message, the sender's id when it carries no chat,
  and `-1` when it finds neither. Pass the update or the message, not the context.

  ```elixir
  def handle({:command, "whoami", msg}, context) do
    answer(context, "Your id is \#{extract_id(msg)}")
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec extract_id(Update.t() | Message.t()) :: integer()
  def extract_id(u) do
    case extract_chat(u) do
      {:ok, %{id: cid}} ->
        cid

      _ ->
        case extract_user(u) do
          {:ok, %{id: uid}} -> uid
          _ -> -1
        end
    end
  end

  @doc """
  Returns `{:ok, user}` with the user who sent the update or message, and `:error` when
  there is none. Pass the update or the message, not the context. Channel posts have no
  sender: their `from` is empty, so they return `:error`. Use `extract_chat/1` or
  `extract_id/1` when the chat is enough.

  ```elixir
  def handle({:text, _text, msg}, context) do
    {:ok, user} = extract_user(msg)
    answer(context, "Hello, \#{user.first_name}!")
  end
  ```

  See the [Middlewares guide](middlewares.md).
  """
  @spec extract_user(Update.t() | Message.t()) :: {:ok, ExGram.Model.User.t()} | :error
  def extract_user(%{from: u}) when not is_nil(u), do: {:ok, u}
  def extract_user(%{message: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{edited_message: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{channel_post: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{edited_channel_post: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{business_connection: %{user: u}}) when not is_nil(u), do: {:ok, u}
  def extract_user(%{business_message: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{edited_business_message: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{message_reaction: %{user: u}}) when not is_nil(u), do: {:ok, u}
  def extract_user(%{inline_query: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{chosen_inline_result: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{callback_query: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{shipping_query: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{pre_checkout_query: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{purchased_paid_media: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{poll_answer: %{user: u}}) when not is_nil(u), do: {:ok, u}
  def extract_user(%{my_chat_member: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{chat_member: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(%{chat_join_request: m}) when not is_nil(m), do: extract_user(m)
  def extract_user(_), do: :error

  @doc """
  Deprecated alias of `extract_chat/1`. It logs a warning and returns the same `{:ok,
  chat}` or `:error`.

  ```elixir
  {:ok, chat} = extract_group(msg)
  answer(context, "Chat \#{chat.id}")
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec extract_group(Update.t() | Message.t()) :: {:ok, Chat.t()} | :error
  def extract_group(update) do
    Logger.warning("extract_group/1 is deprecated, use extract_chat/1 instead")
    extract_chat(update)
  end

  @doc """
  Returns `{:ok, chat}` with the chat an update or message belongs to, and `:error` when
  there is none. Pass the update or the message, not the context.

  ```elixir
  def handle({:command, "where", msg}, context) do
    {:ok, chat} = extract_chat(msg)
    answer(context, "This chat is a \#{chat.type}")
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec extract_chat(Update.t()) :: {:ok, Chat.t()} | :error
  def extract_chat(%{chat: c}) when not is_nil(c), do: {:ok, c}
  def extract_chat(%{message: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{edited_message: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{callback_query: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{business_message: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{edited_business_message: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{deleted_business_messages: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{channel_post: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{edited_channel_post: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{message_reaction: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{message_reaction_count: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{poll_answer: %{voter_chat: c}}) when not is_nil(c), do: {:ok, c}
  def extract_chat(%{my_chat_member: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{chat_member: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{chat_join_request: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{chat_boost: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(%{removed_chat_boost: m}) when not is_nil(m), do: extract_chat(m)
  def extract_chat(_), do: :error

  @doc """
  Returns the id of a callback query: from the callback query itself, from an update whose
  `callback_query` field carries one, or from the id given directly, and `:error` when
  there is none.

  ```elixir
  def handle({:callback_query, query}, context) do
    callback_id = extract_callback_id(query)
    ExGram.answer_callback_query(callback_id, text: "Done", bot: context.name)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  def extract_callback_id(%{callback_query: m}) when not is_nil(m), do: extract_callback_id(m)
  def extract_callback_id(%{id: cid, data: _data}), do: cid
  def extract_callback_id(cid) when is_binary(cid), do: cid
  def extract_callback_id(_), do: :error

  @doc """
  Returns the id a response to an update or a message is addressed to: the message id for
  a message or a message update, otherwise the id of the callback query or inline query.
  `answer_inline_query/2` uses it to fill in the query id.

  ```elixir
  def handle({:inline_query, query}, context) do
    id = extract_response_id(query)
    ExGram.answer_inline_query(id, [], cache_time: 0, bot: context.name)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  def extract_response_id(%{message_id: id}) when not is_nil(id), do: id
  def extract_response_id(%{id: id}) when not is_nil(id), do: id
  def extract_response_id(%{message: m}) when not is_nil(m), do: extract_response_id(m)
  def extract_response_id(%{callback_query: m}) when not is_nil(m), do: extract_response_id(m)
  def extract_response_id(%{inline_query: m}) when not is_nil(m), do: extract_response_id(m)
  def extract_response_id(%{edited_message: m}) when not is_nil(m), do: extract_response_id(m)
  def extract_response_id(%{channel_post: m}) when not is_nil(m), do: extract_response_id(m)
  def extract_response_id(%{edited_channel_post: m}) when not is_nil(m), do: extract_response_id(m)
  def extract_response_id(_), do: :error

  @doc """
  Returns the message id of a message, or of the message an update carries, and `:error`
  when there is none.

  ```elixir
  def handle({:command, "cleanup", msg}, context) do
    message_id = extract_message_id(msg)
    ExGram.delete_message(extract_id(msg), message_id, bot: context.name)
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  def extract_message_id(%{message_id: id}), do: id
  def extract_message_id(%{message: m}) when not is_nil(m), do: extract_message_id(m)
  def extract_message_id(%{edited_message: m}) when not is_nil(m), do: extract_message_id(m)
  def extract_message_id(%{channel_post: m}) when not is_nil(m), do: extract_message_id(m)
  def extract_message_id(%{edited_channel_post: m}) when not is_nil(m), do: extract_message_id(m)
  def extract_message_id(_), do: :error

  @type update_type ::
          :message
          | :edited_message
          | :channel_post
          | :edited_channel_post
          | :business_connection
          | :business_message
          | :edited_business_message
          | :deleted_business_messages
          | :message_reaction
          | :message_reaction_count
          | :inline_query
          | :chosen_inline_result
          | :callback_query
          | :shipping_query
          | :pre_checkout_query
          | :purchased_paid_media
          | :poll
          | :poll_answer
          | :my_chat_member
          | :chat_member
          | :chat_join_request
          | :chat_boost
          | :removed_chat_boost
  @doc """
  Returns `{:ok, type}` with the kind of update (`:message`, `:callback_query`,
  `:inline_query` and so on), or `:error` when it carries none of the known fields.

  ```elixir
  def call(context, _opts) do
    require Logger
    {:ok, type} = extract_update_type(context.update)
    Logger.info("Handling \#{type}")
    context
  end
  ```

  See the [Middlewares guide](middlewares.md).
  """
  @spec extract_update_type(Update.t()) :: {:ok, update_type()} | :error
  def extract_update_type(%{message: m}) when not is_nil(m), do: {:ok, :message}
  def extract_update_type(%{edited_message: m}) when not is_nil(m), do: {:ok, :edited_message}
  def extract_update_type(%{channel_post: m}) when not is_nil(m), do: {:ok, :channel_post}

  def extract_update_type(%{edited_channel_post: m}) when not is_nil(m), do: {:ok, :edited_channel_post}

  def extract_update_type(%{business_connection: m}) when not is_nil(m), do: {:ok, :business_connection}
  def extract_update_type(%{business_message: m}) when not is_nil(m), do: {:ok, :business_message}

  def extract_update_type(%{edited_business_message: m}) when not is_nil(m), do: {:ok, :edited_business_message}

  def extract_update_type(%{deleted_business_messages: m}) when not is_nil(m), do: {:ok, :deleted_business_messages}

  def extract_update_type(%{message_reaction: m}) when not is_nil(m), do: {:ok, :message_reaction}

  def extract_update_type(%{message_reaction_count: m}) when not is_nil(m), do: {:ok, :message_reaction_count}

  def extract_update_type(%{inline_query: m}) when not is_nil(m), do: {:ok, :inline_query}

  def extract_update_type(%{chosen_inline_result: m}) when not is_nil(m), do: {:ok, :chosen_inline_result}

  def extract_update_type(%{callback_query: m}) when not is_nil(m), do: {:ok, :callback_query}
  def extract_update_type(%{shipping_query: m}) when not is_nil(m), do: {:ok, :shipping_query}

  def extract_update_type(%{pre_checkout_query: m}) when not is_nil(m), do: {:ok, :pre_checkout_query}

  def extract_update_type(%{purchased_paid_media: m}) when not is_nil(m), do: {:ok, :purchased_paid_media}

  def extract_update_type(%{poll: m}) when not is_nil(m), do: {:ok, :poll}
  def extract_update_type(%{poll_answer: m}) when not is_nil(m), do: {:ok, :poll_answer}
  def extract_update_type(%{my_chat_member: m}) when not is_nil(m), do: {:ok, :my_chat_member}
  def extract_update_type(%{chat_member: m}) when not is_nil(m), do: {:ok, :chat_member}

  def extract_update_type(%{chat_join_request: m}) when not is_nil(m), do: {:ok, :chat_join_request}

  def extract_update_type(%{chat_boost: m}) when not is_nil(m), do: {:ok, :chat_boost}

  def extract_update_type(%{removed_chat_boost: m}) when not is_nil(m), do: {:ok, :removed_chat_boost}

  def extract_update_type(_), do: :error

  @type message_type ::
          :text
          | :animation
          | :audio
          | :document
          | :photo
          | :sticker
          | :story
          | :video
          | :video_note
          | :voice
          | :contact
          | :dice
          | :game
          | :poll
          | :venue
          | :location
          | :invoice
          | :successful_payment
          | :giveaway
  @doc """
  Returns `{:ok, type}` with the kind of message (`:text`, `:photo`, `:document` and so
  on), or `:error` when it carries none of the known fields. Text and captioned
  messages reach the handler as `{:text, text, msg}`, so only uncaptioned media
  arrives as `{:message, msg}`.

  ```elixir
  def handle({:message, msg}, context) do
    case extract_message_type(msg) do
      {:ok, :photo} -> answer(context, "Nice picture!")
      _ -> context
    end
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec extract_message_type(Message.t()) :: {:ok, message_type()} | :error
  def extract_message_type(%{text: m}) when not is_nil(m), do: {:ok, :text}
  def extract_message_type(%{animation: m}) when not is_nil(m), do: {:ok, :animation}
  def extract_message_type(%{audio: m}) when not is_nil(m), do: {:ok, :audio}
  def extract_message_type(%{document: m}) when not is_nil(m), do: {:ok, :document}
  def extract_message_type(%{photo: m}) when not is_nil(m), do: {:ok, :photo}
  def extract_message_type(%{sticker: m}) when not is_nil(m), do: {:ok, :sticker}
  def extract_message_type(%{story: m}) when not is_nil(m), do: {:ok, :story}
  def extract_message_type(%{video: m}) when not is_nil(m), do: {:ok, :video}
  def extract_message_type(%{video_note: m}) when not is_nil(m), do: {:ok, :video_note}
  def extract_message_type(%{voice: m}) when not is_nil(m), do: {:ok, :voice}
  def extract_message_type(%{contact: m}) when not is_nil(m), do: {:ok, :contact}
  def extract_message_type(%{dice: m}) when not is_nil(m), do: {:ok, :dice}
  def extract_message_type(%{game: m}) when not is_nil(m), do: {:ok, :game}
  def extract_message_type(%{poll: m}) when not is_nil(m), do: {:ok, :poll}
  def extract_message_type(%{venue: m}) when not is_nil(m), do: {:ok, :venue}
  def extract_message_type(%{location: m}) when not is_nil(m), do: {:ok, :location}
  def extract_message_type(%{invoice: m}) when not is_nil(m), do: {:ok, :invoice}

  def extract_message_type(%{successful_payment: m}) when not is_nil(m), do: {:ok, :successful_payment}

  def extract_message_type(%{giveaway: m}) when not is_nil(m), do: {:ok, :giveaway}
  def extract_message_type(_), do: :error

  @doc """
  Returns the arguments that address, for editing, the message carried by the given update
  or callback query: `message_id` and `chat_id` for a regular message, or
  `inline_message_id` for an inline one. A callback query nested in an update is unwrapped,
  and a bare message is accepted as it is. The edit responses call it, so a handler rarely
  needs it.

  ```elixir
  def handle({:callback_query, query}, context) do
    params = extract_inline_id_params(query)
    ExGram.edit_message_text("Corrected", Keyword.new(params) ++ [bot: context.name])
  end
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  def extract_inline_id_params(%{message: %{message_id: mid}} = m), do: %{message_id: mid, chat_id: extract_id(m)}

  def extract_inline_id_params(%{callback_query: m}) when not is_nil(m), do: extract_inline_id_params(m)

  def extract_inline_id_params(%{message_id: mid, chat: %{id: chat_id}}) when is_integer(mid),
    do: %{message_id: mid, chat_id: chat_id}

  def extract_inline_id_params(%{inline_message_id: mid}) when not is_nil(mid), do: %{inline_message_id: mid}

  def extract_inline_id_params(other) do
    raise %ExGram.Error{
      code: :invalid_dsl_args,
      message:
        "extract_inline_id_params/1 expects a message or callback query carrying " <>
          "a message or inline_message_id, got: " <>
          inspect(other, limit: 5, printable_limit: 50)
    }
  end

  @doc """
  Executes every queued answer, records the results in `responses` and marks the context
  as halted. The dispatcher calls it once a handler returns, so a handler does not call
  it itself.

  ```elixir
  %ExGram.Cnt{halted: true, responses: [_ | _]} =
    context
    |> answer("Hello")
    |> send_answers()
  ```

  See the [Sending Messages guide](sending-messages.md).
  """
  @spec send_answers(Cnt.t()) :: Cnt.t()
  def send_answers(%Cnt{halted: true} = cnt), do: cnt
  def send_answers(%Cnt{middleware_halted: true} = cnt), do: cnt

  def send_answers(%Cnt{answers: answers, name: name, halted: false, middleware_halted: false} = cnt) do
    msg = extract_msg(cnt)
    responses = send_all_answers(answers, name, msg)
    %{cnt | responses: responses, halted: true}
  end

  defp add_answer(resp, %Cnt{answers: answers} = cnt) do
    answers = answers ++ [{:response, resp}]
    %{cnt | answers: answers}
  end

  defp add_on_result(%Cnt{answers: answers} = cnt, func) do
    answers = answers ++ [{:on_result, func}]
    %{cnt | answers: answers}
  end

  defp extract_msg(%Cnt{update: %Update{} = u}) do
    u = Map.from_struct(u)
    {_, msg} = Enum.find(u, fn {_, m} -> is_map(m) end)
    msg
  end

  defp extract_msg(_), do: nil

  defp send_all_answers(answers, name, msg), do: send_all_answers(answers, name, msg, [])

  defp send_all_answers([], _, _, responses), do: responses

  defp send_all_answers([{:response, answer} | answers], name, msg, responses) do
    response =
      answer
      |> put_name_if_not(name)
      |> Responses.set_msg(msg)
      |> Responses.execute()

    responses = responses ++ [response]

    send_all_answers(answers, name, msg, responses)
  end

  defp send_all_answers([{:on_result, callback} | answers], name, msg, responses) do
    case Enum.split(responses, -1) do
      {_, []} ->
        error = %ExGram.Error{
          code: :unknown_answer,
          message: "On Result callback should have a response before."
        }

        responses = responses ++ [{:error, error}]

        send_all_answers(answers, name, msg, responses)

      {resp, [last_response]} ->
        response = callback.(last_response, name)
        responses = resp ++ [response]
        send_all_answers(answers, name, msg, responses)
    end
  end

  defp send_all_answers([answer | answers], name, msg, responses) do
    error = %ExGram.Error{
      code: :unknown_answer,
      message: "Unknown answer: #{inspect(answer)}",
      metadata: %{answer: answer}
    }

    responses = responses ++ [{:error, error}]
    send_all_answers(answers, name, msg, responses)
  end

  defp put_name_if_not(%{ops: ops} = base, name) when is_list(ops) do
    %{base | ops: put_name_if_not(ops, name)}
  end

  defp put_name_if_not(keyword, name) do
    case {Keyword.fetch(keyword, :token), Keyword.fetch(keyword, :bot)} do
      {:error, :error} -> Keyword.put(keyword, :bot, name)
      _ -> keyword
    end
  end
end
