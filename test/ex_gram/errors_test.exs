defmodule ExGram.ErrorsTest do
  use ExUnit.Case, async: true

  setup {ExGram.Test, :verify_on_exit!}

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

  describe "error metadata" do
    test "records the method of a call that the API rejected" do
      ExGram.Test.stub_error(
        :send_message,
        %ExGram.Error{code: 403, message: "Forbidden", metadata: %{parameters: []}}
      )

      assert {:error, %ExGram.Error{metadata: metadata}} = ExGram.send_message(123, "Hi")

      assert %{method: "sendMessage", parameters: [], bot: nil} = metadata
    end

    test "records the method when the response is not the expected type" do
      ExGram.Test.stub(:get_chat, true)

      assert {:error, %ExGram.Error{metadata: metadata}} = ExGram.get_chat(123)

      assert %{method: "getChat", bot: nil} = metadata
    end

    test "keeps metadata that is not a map" do
      ExGram.Test.stub_error(
        :send_message,
        %ExGram.Error{code: 400, message: "nope", metadata: "boom"}
      )

      assert {:error, %ExGram.Error{metadata: metadata}} = ExGram.send_message(123, "Hi")

      assert metadata == %{method: "sendMessage", bot: nil, raw: "boom"}
    end

    test "carries the same metadata on the raised error" do
      ExGram.Test.stub_error(
        :send_message,
        %ExGram.Error{code: 403, message: "Forbidden", metadata: %{parameters: []}}
      )

      error = assert_raise ExGram.Error, fn -> ExGram.send_message!(123, "Hi") end

      assert %{method: "sendMessage", parameters: [], bot: nil} = error.metadata
    end

    test "records the method on a parameter error" do
      assert {:error, %ExGram.Error{metadata: metadata}} = ExGram.get_chat(nil)

      assert metadata == %{method: "getChat", bot: nil}
    end

    test "records the method and bot on a missing-token error" do
      assert {:error, %ExGram.Error{code: :missing_token, metadata: metadata}} =
               ExGram.send_message(123, "Hi", token: {:system, "BOT_TOKEN"})

      assert metadata == %{method: "sendMessage", bot: nil}
    end

    test "records the method and bot on a missing-token error for a bot" do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:error, %ExGram.Error{code: :missing_token, metadata: metadata}} =
                   ExGram.send_message(123, "Hi", bot: :unregistered_errors_test_bot)

          assert metadata == %{method: "sendMessage", bot: :unregistered_errors_test_bot}
        end)

      assert log =~ "not registered"
    end

    test "records the method and the bot of a DSL answer" do
      assert {:ok, _} = Registry.register(Registry.ExGram, :errors_test_bot, "TOKEN")

      ExGram.Test.stub_error(
        :send_message,
        %ExGram.Error{code: 403, message: "Forbidden", metadata: %{parameters: []}}
      )

      cnt = %ExGram.Cnt{
        name: :errors_test_bot,
        answers: [{:response, %ExGram.Responses.Answer{text: "Hi", ops: []}}]
      }

      assert %ExGram.Cnt{responses: [{:error, %ExGram.Error{metadata: metadata}}]} =
               ExGram.Dsl.send_answers(cnt)

      assert %{method: "sendMessage", parameters: [], bot: :errors_test_bot} = metadata
    end
  end

  describe "rate limit retry hint" do
    test "carries the retry hint of a flood control response" do
      error =
        ExGram.Error.from_api_response(%{
          ok: false,
          error_code: 429,
          description: "Too Many Requests: retry after 30",
          parameters: %{retry_after: 30}
        })

      assert %ExGram.Error{code: 429, message: "Too Many Requests: retry after 30", retry_after: 30} = error
      assert error.metadata == %{parameters: %{retry_after: 30}}
    end

    test "has no retry hint when the response has no parameters" do
      error = ExGram.Error.from_api_response(%{ok: false, error_code: 403, description: "Forbidden"})

      assert %ExGram.Error{code: 403, message: "Forbidden", retry_after: nil} = error
      assert error.metadata == %{parameters: []}
    end

    test "has no retry hint when the parameters ask for something else" do
      error =
        ExGram.Error.from_api_response(%{
          ok: false,
          error_code: 400,
          description: "Bad Request: group chat was upgraded",
          parameters: %{migrate_to_chat_id: -1_004_123_456_789}
        })

      assert %ExGram.Error{retry_after: nil} = error
      assert error.metadata == %{parameters: %{migrate_to_chat_id: -1_004_123_456_789}}
    end

    test "defaults to no retry hint" do
      assert %ExGram.Error{retry_after: nil} = %ExGram.Error{}
    end

    test "reads a string-keyed error body" do
      error =
        ExGram.Error.from_api_response(%{
          "ok" => false,
          "error_code" => 429,
          "description" => "Too Many Requests: retry after 30",
          "parameters" => %{"retry_after" => 30}
        })

      assert %ExGram.Error{code: 429, message: "Too Many Requests: retry after 30", retry_after: 30} = error
      assert error.metadata == %{parameters: %{"retry_after" => 30}}
    end

    test "reads retry_after under a string key in atom-keyed parameters" do
      error =
        ExGram.Error.from_api_response(%{
          ok: false,
          error_code: 429,
          description: "Too Many Requests",
          parameters: %{"retry_after" => 7}
        })

      assert error.retry_after == 7
    end

    test "ignores a retry_after that is not a non-negative integer" do
      for value <- [-1, "30", 1.5] do
        error =
          ExGram.Error.from_api_response(%{
            ok: false,
            error_code: 429,
            description: "Too Many Requests",
            parameters: %{"retry_after" => value}
          })

        assert error.retry_after == nil
      end
    end

    test "accepts a mix of atom and string keys" do
      error =
        ExGram.Error.from_api_response(%{
          "error_code" => 403,
          description: "Forbidden",
          parameters: %{retry_after: 3}
        })

      assert %ExGram.Error{code: 403, message: "Forbidden", retry_after: 3} = error
    end

    test "a body without a code or a description is an invalid API response, not a raise" do
      assert %ExGram.Error{code: :invalid_api_response, message: message} =
               ExGram.Error.from_api_response(%{ok: false})

      assert message =~ "Invalid API error response"

      assert %ExGram.Error{code: :invalid_api_response} =
               ExGram.Error.from_api_response(%{"error_code" => 403})

      assert %ExGram.Error{code: :invalid_api_response} =
               ExGram.Error.from_api_response(:not_a_map)
    end
  end
end
