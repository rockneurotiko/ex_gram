defmodule ExGram.Dsl.ExtractIdTest do
  use ExUnit.Case, async: true

  import ExGram.Dsl
  import ExGram.TestHelpers

  describe "extract_id/1" do
    test "returns the chat id of a message" do
      message =
        build_message(%{chat: build_chat(%{id: 123}), from: build_user(%{id: 456})})

      assert extract_id(message) == 123
    end

    test "returns the chat id of the message an update carries" do
      message = build_message(%{chat: build_chat(%{id: 123})})

      assert extract_id(build_update(%{message: message})) == 123
    end

    test "returns the sender id when the message carries no chat" do
      message =
        build_message(%{chat: nil, from: build_user(%{id: 456})})

      assert extract_id(message) == 456
    end

    test "returns -1 when there is neither a chat nor a sender" do
      assert extract_id(build_update()) == -1

      message = build_message(%{chat: nil, from: nil})
      assert extract_id(message) == -1
    end
  end
end
