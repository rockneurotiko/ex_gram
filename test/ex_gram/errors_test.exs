defmodule ExGram.ErrorsTest do
  use ExUnit.Case, async: true

  describe "mandatory parameter errors" do
    test "name the parameter instead of reporting its position" do
      assert {:error, %ExGram.Error{message: message}} = ExGram.get_chat(nil)

      assert message =~ "parameter chat_id expected"
      assert message =~ "but got nil"
      refute message =~ ~r/parameter \d/
    end

    test "name the parameter that is not the first one" do
      assert {:error, %ExGram.Error{message: message}} = ExGram.forward_message(1, 2, "not an id")

      assert message =~ "parameter message_id expected [:integer]"
      refute message =~ ~r/parameter \d/
    end

    test "keep the message prefix and set no error code" do
      assert {:error, %ExGram.Error{message: message, code: nil}} = ExGram.get_chat(nil)

      assert String.starts_with?(message, "Mandatory parameter types don't match: ")
    end
  end

  describe "optional parameter errors" do
    test "keep the existing message format" do
      assert {:error, %ExGram.Error{message: message, code: nil}} =
               ExGram.send_message(123, "Hi", message_thread_id: "not a number")

      assert message ==
               "Optional parameter types don't match: parameter message_thread_id expected [:integer] but got \"not a number\""
    end
  end
end
