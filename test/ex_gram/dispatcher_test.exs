defmodule ExGram.DispatcherTest do
  use ExUnit.Case, async: false
  use ExGram.Test

  import ExGram.TestHelpers

  @moduletag :capture_log

  defmodule ReturnValueBot do
    @moduledoc false
    use ExGram.Bot, name: :dispatcher_return_value_bot

    command("ok")
    command("tuple")
    command("string")
    command("built_atom")
    command("built_atom_tuple")
    command("context")

    def handle({:command, :ok, _}, context) do
      answer(context, "dropped")
      :ok
    end

    def handle({:command, :tuple, _}, context) do
      answer(context, "dropped")
      {:error, context}
    end

    def handle({:command, :string, _}, context) do
      answer(context, "dropped")
      {"s3cr3t-user-payload", :ok}
    end

    def handle({:command, :built_atom, _}, context) do
      answer(context, "dropped")
      String.to_atom("s3cr3tATOM")
    end

    def handle({:command, :built_atom_tuple, _}, context) do
      answer(context, "dropped")
      {String.to_atom("s3cr3tATOM"), context}
    end

    def handle({:command, :context, _}, context) do
      answer(context, "kept")
    end
  end

  defmodule NoHandlerBot do
    @moduledoc false
    use ExGram.Bot, name: :dispatcher_no_handler_bot
  end

  setup context do
    {bot_name, _} = ExGram.Test.start_bot(context, ReturnValueBot)
    {:ok, bot_name: bot_name}
  end

  defp update(text) do
    build_update(%{message: build_message(%{chat: build_chat(%{id: 123}), text: text})})
  end

  describe "handler return value" do
    test "warns with the module and the atom when the handler returns :ok", %{bot_name: bot_name} do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert :ok = ExGram.Test.push_update(bot_name, update("/ok"))
        end)

      assert log =~ "ReturnValueBot"
      assert log =~ ":ok"
    end

    test "warns with the first tuple element when the handler returns a tuple", %{bot_name: bot_name} do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert :ok = ExGram.Test.push_update(bot_name, update("/tuple"))
        end)

      assert log =~ "ReturnValueBot"
      assert log =~ ":error"
    end

    test "names only the shape when the handler returns an atom built at runtime", %{bot_name: bot_name} do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert :ok = ExGram.Test.push_update(bot_name, update("/built_atom"))
        end)

      assert log =~ "an atom"
      refute log =~ "s3cr3t"
    end

    test "names only the shape when the first tuple element is built at runtime", %{bot_name: bot_name} do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert :ok = ExGram.Test.push_update(bot_name, update("/built_atom_tuple"))
        end)

      assert log =~ "a tuple"
      refute log =~ "s3cr3t"
    end

    test "names only the shape when the first tuple element is not an atom", %{bot_name: bot_name} do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert :ok = ExGram.Test.push_update(bot_name, update("/string"))
        end)

      assert log =~ "a tuple"
      refute log =~ "s3cr3t"
    end

    test "logs nothing when the handler returns the not-handled sentinel", context do
      {bot_name, _} = ExGram.Test.start_bot(context, NoHandlerBot)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert :ok = ExGram.Test.push_update(bot_name, update("just text"))
        end)

      assert log == ""
    end

    test "logs nothing when the handler returns the context", %{bot_name: bot_name} do
      ExGram.Test.stub(:send_message, %{
        message_id: 1,
        chat: %{id: 123, type: "private"},
        date: 0,
        text: "kept"
      })

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert :ok = ExGram.Test.push_update(bot_name, update("/context"))
        end)

      # The answer was delivered, so the handler really returned the context rather than the sentinel.
      assert [{:post, :send_message, _body}] = ExGram.Test.get_calls()
      assert log == ""
    end
  end
end
