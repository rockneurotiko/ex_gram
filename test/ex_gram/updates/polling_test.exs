defmodule ExGram.Updates.PollingTest do
  use ExUnit.Case, async: false
  use ExGram.Test

  alias ExGram.Updates.Polling

  @moduletag :capture_log

  @token "polling-test-token"

  # The worker asks for updates every 100 milliseconds, so a rate-limited wait is only
  # observable as a gap clearly longer than that. Windows and bounds are wide because a
  # loaded scheduler stretches every timer; only the lower bounds of a wait are asserted,
  # since load can delay a fetch but never make it arrive early. One test waits out a
  # five second network-error wait in full; the hintless rate limit test only covers the
  # interval being exceeded, because waiting out its wait would add seconds for the same
  # delay code path as the network error case.
  @fetch_window 10_000
  @rate_limit_hint 2
  @quick_retry_window 1_000
  @error_wait_window 6_000

  defmodule Bot do
    @moduledoc false
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, [])

    def init(state), do: {:ok, state}

    def handle_call({:update, _update}, _from, state), do: {:reply, :ok, state}
  end

  test "a rate limit with a retry hint waits that long before fetching again" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(429, @rate_limit_hint)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, @fetch_window
    refute_receive {:fetch, _}, 1_000
    assert_receive {:fetch, second}, @fetch_window

    assert second - first >= @rate_limit_hint * 1_000 - 500

    stop_polling(pid)
  end

  test "a rate limit with a zero retry hint does not spin" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(429, 0)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, @fetch_window
    assert_receive {:fetch, second}, @fetch_window

    assert second - first >= 50

    stop_polling(pid)
  end

  test "a retry hint longer than a timer can hold does not take the worker down" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(429, 5_000_000)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    {supervisor, pid} = start_polling_supervised()
    ref = Process.monitor(pid)

    assert_receive {:fetch, _}, @fetch_window

    refute_receive {:DOWN, ^ref, :process, ^pid, _reason}, 500
    assert Process.alive?(pid)

    Supervisor.stop(supervisor)
  end

  test "a rate limit without a retry hint waits longer than the polling interval" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(429, nil)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, _first}, @fetch_window
    refute_receive {:fetch, _}, @quick_retry_window
    assert Process.alive?(pid)

    stop_polling(pid)
  end

  test "a network error waits five seconds instead of retrying at the polling interval" do
    test_pid = self()

    ExGram.Test.expect(
      :get_updates,
      recording_fetch(test_pid, {:error, %ExGram.Error{code: :econnrefused, message: "econnrefused"}})
    )

    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, @fetch_window
    refute_receive {:fetch, _}, @quick_retry_window
    assert_receive {:fetch, second}, @error_wait_window

    assert second - first >= 4_500
    assert Process.alive?(pid)

    stop_polling(pid)
  end

  test "an authentication error stops the worker with the error code in the reason" do
    test_pid = self()
    ExGram.Test.stub(:get_updates, gated_error(test_pid, {:error, error(401, nil)}))

    {supervisor, pid} = start_polling_supervised()
    ref = Process.monitor(pid)

    assert_receive {:fetch, _}, @fetch_window
    send(pid, :release)

    assert_receive {:DOWN, ^ref, :process, ^pid, reason}, @fetch_window

    assert reason == {:shutdown, {:authentication_failed, 401}}

    Supervisor.stop(supervisor)
  end

  test "a stopped worker is not restarted by its supervisor" do
    test_pid = self()
    ExGram.Test.stub(:get_updates, gated_error(test_pid, {:error, error(401, nil)}))

    {supervisor, pid} = start_polling_supervised()
    ref = Process.monitor(pid)

    assert_receive {:fetch, _}, @fetch_window
    send(pid, :release)

    assert_receive {:DOWN, ^ref, :process, ^pid, {:shutdown, {:authentication_failed, 401}}},
                   @fetch_window

    # A worker started again by the supervisor would fetch again within one interval.
    refute_receive {:fetch, _}, 500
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

  # The worker's first fetch is 100 ms after init, so an ungated error can stop it before the
  # test installs its monitor: the response waits for :release instead. The timeout only ends
  # a run that fails before releasing it.
  defp gated_error(test_pid, response) do
    fn _body ->
      send(test_pid, {:fetch, System.monotonic_time(:millisecond)})

      receive do
        :release -> response
      after
        @fetch_window -> response
      end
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
