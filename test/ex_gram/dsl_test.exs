defmodule ExGram.DslTest do
  use ExUnit.Case, async: true

  import ExGram.Dsl
  import ExGram.TestHelpers

  alias ExGram.Cnt
  alias ExGram.Responses.EditInline
  alias ExGram.Responses.EditMarkup

  # --- edit/3 ---

  describe "edit/3" do
    test "queues an inline edit of the message text" do
      assert %Cnt{answers: [{:response, %EditInline{text: "edited", ops: []}}]} =
               edit(Cnt.new(), :inline, "edited")
    end

    test "queues a markup edit" do
      ops = [reply_markup: %{inline_keyboard: []}]

      assert %Cnt{answers: [{:response, %EditMarkup{ops: ^ops}}]} = edit(Cnt.new(), :markup, ops)
    end

    test "raises the library error when the kind is not an edit kind" do
      error = assert_raise(ExGram.Error, fn -> edit(Cnt.new(), :reply, "edited") end)

      assert %ExGram.Error{code: :invalid_dsl_args} = error
      assert Exception.message(error) =~ ":reply"
      assert Exception.message(error) =~ "edit/3 expects :inline or :markup as the second argument"
    end
  end

  # --- edit/4 ---

  describe "edit/4" do
    test "queues an inline edit with options" do
      ops = [reply_markup: %{inline_keyboard: []}]

      assert %Cnt{answers: [{:response, %EditInline{text: "edited", ops: ^ops}}]} =
               edit(Cnt.new(), :inline, "edited", ops)
    end

    test "queues a markup edit of a message" do
      message = build_message()
      message_id = message.message_id
      chat_id = message.chat.id
      callback = build_callback_query(%{message: message})
      ops = [reply_markup: %{inline_keyboard: []}]

      assert %Cnt{answers: [{:response, answer}]} = edit(Cnt.new(), :markup, callback, ops)

      assert %EditMarkup{message_id: ^message_id, chat_id: ^chat_id, ops: ^ops} = answer
    end

    test "queues a markup edit of an inline callback carried by an update" do
      callback = build_callback_query(%{inline_message_id: "inline-1"})
      update = build_update(%{callback_query: callback})
      ops = [reply_markup: %{inline_keyboard: []}]

      assert %Cnt{answers: [{:response, answer}]} = edit(Cnt.new(), :markup, update, ops)

      assert %EditMarkup{inline_message_id: "inline-1", ops: ^ops} = answer
    end

    test "queues a markup edit of a bare message" do
      message = build_message()
      message_id = message.message_id
      chat_id = message.chat.id
      ops = [reply_markup: %{inline_keyboard: []}]

      assert %Cnt{answers: [{:response, answer}]} = edit(Cnt.new(), :markup, message, ops)

      assert %EditMarkup{message_id: ^message_id, chat_id: ^chat_id, ops: ^ops} = answer
    end

    test "raises the library error when the kind is not an edit kind" do
      error = assert_raise(ExGram.Error, fn -> edit(Cnt.new(), :reply, "edited", []) end)

      assert %ExGram.Error{code: :invalid_dsl_args} = error
      assert Exception.message(error) =~ ":reply"
      assert Exception.message(error) =~ "edit/4 expects :inline or :markup as the second argument"
    end
  end

  # --- edit/5 ---

  describe "edit/5" do
    test "queues an inline edit of a message text" do
      message = build_message()
      message_id = message.message_id
      chat_id = message.chat.id
      callback = build_callback_query(%{message: message})
      ops = [reply_markup: %{inline_keyboard: []}]

      assert %Cnt{answers: [{:response, answer}]} =
               edit(Cnt.new(), :inline, callback, "edited", ops)

      assert %EditInline{text: "edited", message_id: ^message_id, chat_id: ^chat_id, ops: ^ops} =
               answer
    end

    test "queues an inline edit of an inline callback carried by an update" do
      callback = build_callback_query(%{inline_message_id: "inline-1"})
      update = build_update(%{callback_query: callback})

      assert %Cnt{answers: [{:response, answer}]} = edit(Cnt.new(), :inline, update, "edited", [])

      assert %EditInline{text: "edited", inline_message_id: "inline-1", ops: []} = answer
    end

    test "raises the library error when a callback carries no message or inline id" do
      callback = build_callback_query(%{message: nil, inline_message_id: nil})
      update = build_update(%{callback_query: callback})

      error = assert_raise(ExGram.Error, fn -> edit(Cnt.new(), :inline, update, "edited", []) end)

      assert %ExGram.Error{code: :invalid_dsl_args} = error
      assert Exception.message(error) =~ "extract_inline_id_params/1"
    end

    test "queues a markup edit of a message, ignoring its text argument" do
      message = build_message()
      message_id = message.message_id
      chat_id = message.chat.id
      callback = build_callback_query(%{message: message})
      ops = [reply_markup: %{inline_keyboard: []}]

      assert %Cnt{answers: [{:response, answer}]} =
               edit(Cnt.new(), :markup, callback, "ignored", ops)

      assert %EditMarkup{message_id: ^message_id, chat_id: ^chat_id, ops: ^ops} = answer
    end

    test "raises the library error when the kind is not an edit kind" do
      error = assert_raise(ExGram.Error, fn -> edit(Cnt.new(), :reply, nil, "edited", []) end)

      assert %ExGram.Error{code: :invalid_dsl_args} = error
      assert Exception.message(error) =~ ":reply"
      assert Exception.message(error) =~ "second argument"
    end

    test "can be rescued on the struct" do
      rescued =
        try do
          edit(Cnt.new(), :reply, nil, "edited", [])
        rescue
          error in ExGram.Error -> error
        end

      assert %ExGram.Error{code: :invalid_dsl_args} = rescued
      assert Exception.message(rescued) =~ ":reply"
    end
  end

  # --- extract_response_id/1 and extract_message_id/1 ---

  describe "extract_response_id/1" do
    test "reads the message id of a channel post" do
      message = build_message(%{message_id: 7})

      assert extract_response_id(build_update(%{channel_post: message})) == 7
    end

    test "reads the message id of an edited channel post" do
      message = build_message(%{message_id: 8})

      assert extract_response_id(build_update(%{edited_channel_post: message})) == 8
    end

    test "returns :error when the shape carries no id" do
      assert extract_response_id(build_update()) == :error
      assert extract_response_id(%{}) == :error
      assert extract_response_id(nil) == :error
    end
  end

  describe "extract_message_id/1" do
    test "reads the message id of a channel post" do
      message = build_message(%{message_id: 7})

      assert extract_message_id(build_update(%{channel_post: message})) == 7
    end

    test "returns :error when the update carries no message" do
      assert extract_message_id(build_update()) == :error
    end
  end
end
