defmodule ExGram.Updates.PollingTest do
  use ExUnit.Case, async: false
  use ExGram.Test

  alias ExGram.Updates.Polling

  @moduletag :capture_log

  @token "polling-test-token"

  # The worker waits are injected (see polling_opts/1) at test scale: a 10 ms polling
  # interval, a 50 ms failure wait and a 60 ms cap on retry hints, instead of the real
  # 100 ms, 5_000 ms and one hour. Timers never fire early, so only lower bounds derived
  # from those injected values are asserted; load can delay a fetch but never make it
  # arrive early. Fetch windows are caps on how long a wait may take to show up, not
  # waits of their own. Retry waits are asserted from the worker's own timestamps,
  # never from refute windows anchored at the test process: a pause there would move
  # the window over a correct retry and fail a worker that waited properly.
  @fetch_window 1_000
  @polling_timeout 10
  @error_timeout 50
  @max_retry_delay 60
  @rate_limit_hint 2

  defmodule Bot do
    @moduledoc false
    use GenServer

    def start_link(_), do: GenServer.start_link(__MODULE__, [])

    def init(state), do: {:ok, state}

    def handle_call({:update, _update}, _from, state), do: {:reply, :ok, state}
  end

  test "a rate limit with a retry hint waits longer than the polling interval before fetching again" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(429, @rate_limit_hint)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, @fetch_window
    assert_receive {:fetch, second}, @fetch_window

    # The two second hint is clamped to the injected maximum, so the gap is that cap:
    # well above the polling interval, well below the hint itself.
    assert second - first >= @max_retry_delay - 10
    assert second - first < 1_000

    stop_polling(pid)
  end

  test "a rate limit with a zero retry hint does not spin" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(429, 0)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, @fetch_window
    assert_receive {:fetch, second}, @fetch_window

    assert second - first >= @polling_timeout - 5

    stop_polling(pid)
  end

  test "a retry hint longer than a timer can hold does not take the worker down" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(429, 5_000_000)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    # The production cap (one hour) is kept here: the clamp to it is what keeps the
    # computed delay inside what a timer can hold, so only the crash is waited out.
    {supervisor, pid} = start_polling_supervised(max_retry_delay: 60 * 60 * 1000)
    ref = Process.monitor(pid)

    assert_receive {:fetch, _}, @fetch_window

    refute_receive {:DOWN, ^ref, :process, ^pid, _reason}, 100
    assert Process.alive?(pid)

    Supervisor.stop(supervisor)
  end

  test "a rate limit without a retry hint waits longer than the polling interval" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(429, nil)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, @fetch_window
    assert_receive {:fetch, second}, @fetch_window

    assert second - first >= @error_timeout - 10
    assert second - first < 1_000
    assert Process.alive?(pid)

    stop_polling(pid)
  end

  test "a network error waits longer than the polling interval instead of retrying at it" do
    test_pid = self()

    ExGram.Test.expect(
      :get_updates,
      recording_fetch(test_pid, {:error, %ExGram.Error{code: :econnrefused, message: "econnrefused"}})
    )

    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, @fetch_window
    assert_receive {:fetch, second}, @fetch_window

    assert second - first >= @error_timeout - 10
    assert second - first < 1_000
    assert Process.alive?(pid)

    stop_polling(pid)
  end

  test "startup fails when max_retry_delay is below polling_timeout" do
    Process.flag(:trap_exit, true)

    assert {:error, {%ArgumentError{message: message}, _stack}} =
             Polling.start_link(polling_opts(max_retry_delay: 5))

    assert message =~ "max_retry_delay"
  end

  test "an unknown message during a retry wait does not shorten it" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(429, nil)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, @fetch_window
    send(pid, :not_a_fetch)
    assert_receive {:fetch, second}, @fetch_window

    assert second - first >= @error_timeout - 10
    assert second - first < 1_000

    stop_polling(pid)
  end

  test "repeated system state reads during a retry wait do not restart it" do
    test_pid = self()
    ExGram.Test.expect(:get_updates, recording_fetch(test_pid, {:error, error(500, nil)}))
    ExGram.Test.stub(:get_updates, recording_fetch(test_pid, []))

    pid = start_polling()

    assert_receive {:fetch, first}, @fetch_window

    # A GenServer timeout restarts in full on every system message, so reads
    # faster than the wait would starve it; the explicit timer must not care.
    spawn(fn ->
      try do
        for _ <- 1..60 do
          :sys.get_state(pid)
          Process.sleep(5)
        end
      catch
        _, _ -> :ok
      end
    end)

    assert_receive {:fetch, second}, 150
    assert second - first < 1_000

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
    refute_receive {:fetch, _}, 100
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

  # The worker's first fetch is one polling interval after init, so an ungated error can stop it before the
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

  defp start_polling(extra_opts \\ []) do
    {:ok, pid} = Polling.start_link(polling_opts(extra_opts))
    on_exit(fn -> stop_polling(pid) end)
    pid
  end

  defp start_polling_supervised(extra_opts \\ []) do
    {:ok, supervisor} = Supervisor.start_link([{Polling, polling_opts(extra_opts)}], strategy: :one_for_one)
    [{_, pid, _, _}] = Supervisor.which_children(supervisor)
    {supervisor, pid}
  end

  defp polling_opts(extra_opts) do
    Map.merge(
      %{
        bot: start_supervised!(Bot),
        token: @token,
        delete_webhook: false,
        polling_timeout: @polling_timeout,
        error_polling_timeout: @error_timeout,
        max_retry_delay: @max_retry_delay
      },
      Map.new(extra_opts)
    )
  end

  defp stop_polling(pid) do
    if Process.alive?(pid), do: GenServer.stop(pid)
  end
end
