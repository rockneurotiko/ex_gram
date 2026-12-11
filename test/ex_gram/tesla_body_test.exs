defmodule ExGram.TeslaBodyTest do
  # The Tesla adapter is pointed at Tesla.Mock, whose responses run back through the
  # same JSON middleware a real response does. These tests cannot run concurrently
  # with anything that reconfigures the Tesla adapter.
  use ExUnit.Case, async: false

  alias ExGram.Error

  setup do
    previous = Application.get_env(:tesla, :adapter)
    Application.put_env(:tesla, :adapter, Tesla.Mock)

    on_exit(fn ->
      if previous do
        Application.put_env(:tesla, :adapter, previous)
      else
        Application.delete_env(:tesla, :adapter)
      end
    end)

    :ok
  end

  test "a JSON string scalar body reaches the classifier as a string, not as a number" do
    # The middleware decodes the wire body "123" to the string 123. Decoding that
    # again would give the integer 123, whose classifier message is the integer.
    assert {:error, %Error{code: :response_status_not_match, message: "123"}} =
             call(~s("123"), [{"content-type", "application/json"}])
  end

  test "a JSON string body that is not valid JSON text is not reported as a body error" do
    # The middleware decodes the wire body "foo" to the string foo. Decoding that
    # again would fail and be reported as :invalid_response_body instead.
    assert {:error, %Error{code: :response_status_not_match, message: "foo"}} =
             call(~s("foo"), [{"content-type", "application/json"}])
  end

  test "a JSON empty string body reaches the classifier as a string" do
    assert {:error, %Error{code: :response_status_not_match, message: ""}} =
             call(~s(""), [{"content-type", "application/json"}])
  end

  test "a JSON null body reaches the classifier as nil" do
    assert {:error, %Error{code: :response_status_not_match, message: nil}} =
             call("null", [{"content-type", "application/json"}])
  end

  test "a zero-byte body is still reported as a body error" do
    assert {:error, %Error{code: :invalid_response_body, message: message}} =
             call("", [{"content-type", "application/json"}])

    assert message =~ "could not be decoded"
  end

  test "a capitalised Content-Type header name does not trigger pass-through" do
    # The middleware looks the header up by the exact lowercase name, so a
    # capitalised name means it skips decoding and the wire body reaches the
    # adapter still quoted. The adapter matches the name the same way, so it
    # decodes the quoted body once to the string 123, and the classifier
    # reports that string as its message.
    assert {:error, %Error{code: :response_status_not_match, message: "123"}} =
             call(~s("123"), [{"Content-Type", "Application/JSON; charset=utf-8"}])
  end

  defp call(wire_body, headers) do
    Tesla.Mock.mock(fn _env -> %Tesla.Env{status: 200, headers: headers, body: wire_body} end)

    {result, _log} =
      ExUnit.CaptureLog.with_log(fn ->
        ExGram.Adapter.Tesla.request(:post, "/sendMessage", %{}, [])
      end)

    result
  end
end
