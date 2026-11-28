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
end
