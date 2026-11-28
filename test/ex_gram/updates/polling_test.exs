defmodule ExGram.Updates.PollingTest do
  use ExUnit.Case, async: false

  alias ExGram.Updates.Polling

  @moduletag :capture_log

  @token "polling-test-token"

  # The worker asks for updates every 100 milliseconds, so a rate-limited wait is only
  # observable as a gap clearly longer than that.
  @polling_interval 100

  defmodule Bot do
    @moduledoc false
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, [])

    def init(state), do: {:ok, state}

    def handle_call({:update, _update}, _from, state), do: {:reply, :ok, state}
  end

  setup do
    ExGram.Test.set_global()
    :ok
  end

  test "a rate limit with a retry hint waits that long before fetching again" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(429, 1)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, 1_000
    assert_receive {:fetch, second}, 3_000

    assert second - first >= 900

    stop_polling(pid)
  end

  test "a rate limit without a retry hint uses the polling interval" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(429, nil)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, 1_000
    assert_receive {:fetch, second}, 1_000

    assert second - first >= div(@polling_interval, 2)
    assert second - first < 900

    stop_polling(pid)
  end

  test "a network error is retried at the polling interval" do
    test_pid = self()

    ExGram.Test.expect(
      :get_updates,
      2,
      recording_fetch(test_pid, {:error, %ExGram.Error{code: :econnrefused, message: "econnrefused"}})
    )

    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, 1_000
    assert_receive {:fetch, second}, 1_000

    assert second - first < 900
    assert Process.alive?(pid)

    stop_polling(pid)
  end

  test "an authentication error stops the worker with the error code in the reason" do
    ExGram.Test.stub_error(:get_updates, error(401, nil))

    {supervisor, pid} = start_polling_supervised()
    ref = Process.monitor(pid)

    assert_receive {:DOWN, ^ref, :process, ^pid, reason}, 1_000

    assert reason == {:shutdown, {:authentication_failed, 401}}

    Supervisor.stop(supervisor)
  end

  test "a stopped worker is not restarted by its supervisor" do
    test_pid = self()
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, {:error, error(401, nil)}))

    {supervisor, pid} = start_polling_supervised()

    assert_receive {:fetch, _}, 1_000

    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, {:shutdown, {:authentication_failed, 401}}}, 1_000

    # A worker started again by the supervisor would fetch again within one interval.
    refute_receive {:fetch, _}, 300
    assert Process.alive?(supervisor)

    Supervisor.stop(supervisor)
  end

  defp error(code, retry_after) do
    %ExGram.Error{code: code, message: "request rejected", retry_after: retry_after}
  end

  defp recording_fetch(test_pid, response) do
    fn _body ->
      send(test_pid, {:fetch, System.monotonic_time(:millisecond)})
      response
    end
  end

  defp start_polling do
    {:ok, pid} = Polling.start_link(polling_opts())
    on_exit(fn -> stop_polling(pid) end)
    pid
  end

  defp start_polling_supervised do
    {:ok, supervisor} = Supervisor.start_link([{Polling, polling_opts()}], strategy: :one_for_one)
    [{_, pid, _, _}] = Supervisor.which_children(supervisor)
    {supervisor, pid}
  end

  defp polling_opts do
    %{
      bot: start_supervised!(Bot),
      token: @token,
      delete_webhook: false
    }
  end

  defp stop_polling(pid) do
    if Process.alive?(pid), do: GenServer.stop(pid)
  end
end
