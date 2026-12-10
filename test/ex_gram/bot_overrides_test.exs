defmodule ExGram.BotOverridesTest do
  # These tests rewrite the configured token, so they cannot run next to other tests.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  defmodule BoundedBot do
    @moduledoc false
    use ExGram.Bot, name: :bounded_handle_error_bot
  end

  defmodule OverridingBot do
    @moduledoc false
    use ExGram.Bot, name: :overriding_start_bot

    def start_link(_opts), do: {:ok, :custom_start_link}

    def child_spec(_opts) do
      %{id: :custom_child_spec, start: {__MODULE__, :start_link, [[]]}, type: :worker}
    end
  end

  defmodule TokenStartupBot do
    @moduledoc false
    use ExGram.Bot, name: :token_startup_test_bot
  end

  setup do
    configured = Application.get_env(:ex_gram, :token)
    Application.delete_env(:ex_gram, :token)

    on_exit(fn ->
      if configured do
        Application.put_env(:ex_gram, :token, configured)
      else
        Application.delete_env(:ex_gram, :token)
      end
    end)

    :ok
  end

  describe "overridable start_link and child_spec" do
    test "a bot module overriding both actually uses its own definitions" do
      assert OverridingBot.start_link(method: :noup) == {:ok, :custom_start_link}
      assert OverridingBot.child_spec(method: :noup).id == :custom_child_spec
    end

    test "the default definitions stay in place for a bot that does not override them" do
      assert %{id: BoundedBot, type: :supervisor} = BoundedBot.child_spec(method: :noup)
    end
  end

  describe "default handle_error bounds" do
    test "a long error message is truncated in the log and returned whole" do
      error = %ExGram.Error{
        code: 400,
        message: String.duplicate("a", 1_000),
        metadata: %{method: "sendMessage"}
      }

      log = capture_log(fn -> assert BoundedBot.handle_error(error) == error end)

      assert log =~ "ExGram error in sendMessage"
      assert log =~ String.duplicate("a", 500)
      refute log =~ String.duplicate("a", 501)
    end

    test "a non-error term is bounded with inspect limits and returned as it is" do
      other = %{payload: String.duplicate("b", 2_000)}

      log = capture_log(fn -> assert BoundedBot.handle_error(other) == other end)

      assert log =~ "ExGram error:"
      refute log =~ String.duplicate("b", 501)
    end
  end

  describe "blank tokens" do
    test "a whitespace-only token option falls back to the configured token at startup" do
      Application.put_env(:ex_gram, :token, "CONFIG_TOKEN")

      start_supervised!({TokenStartupBot, [method: :noup, token: "   ", get_me: false]})

      assert ExGram.Token.fetch(bot: TokenStartupBot.name()) == "CONFIG_TOKEN"
    end

    test "startup refuses when the option and the config are both blank" do
      Application.put_env(:ex_gram, :token, "  ")

      assert {:error, %ExGram.Error{code: :missing_token, message: message}} =
               TokenStartupBot.start_link(method: :noup, token: "", get_me: false)

      assert message =~ "non-blank"
    end

    test "a blank token at the low level is a missing token naming the method" do
      for token <- ["", "   ", " \t\n"] do
        assert {:error, %ExGram.Error{code: :missing_token, metadata: metadata}} =
                 ExGram.send_message(123, "Hi", token: token)

        assert metadata == %{method: "sendMessage", bot: nil}
      end
    end
  end
end
