defmodule ExGram.AdapterTest do
  # Both adapters read the base URL from the application environment, so these tests
  # cannot run concurrently with anything that reconfigures it.
  use ExUnit.Case, async: false

  import ExGram.TestSupport.CodeUnloading

  alias ExGram.Adapter
  alias ExGram.Error

  @adapters [Adapter.Req, Adapter.Tesla]
  @forbidden %{ok: false, error_code: 403, description: "Forbidden: bot was blocked by the user"}

  setup do
    previous = Application.get_env(:ex_gram, :base_url)

    on_exit(fn ->
      if previous do
        Application.put_env(:ex_gram, :base_url, previous)
      else
        Application.delete_env(:ex_gram, :base_url)
      end
    end)

    :ok
  end

  describe "response/1" do
    test "reads a successful envelope as its result" do
      assert {:ok, %{message_id: 1}} =
               Adapter.response({:ok, %{status: 200, body: %{ok: true, result: %{message_id: 1}}}})
    end

    test "an ok false body becomes the API error, with its code and description" do
      assert {:error, %Error{code: 403, message: "Forbidden: bot was blocked by the user"}} =
               Adapter.response({:ok, %{status: 400, body: @forbidden}})
    end

    test "an ok false body is the API error whatever the HTTP status" do
      # The classification reads the envelope, not the status, so a 200 carrying ok: false
      # must not be mistaken for a success.
      assert {:error, %Error{code: 403, message: "Forbidden: bot was blocked by the user"}} =
               Adapter.response({:ok, %{status: 200, body: @forbidden}})
    end

    test "a string-keyed ok false body becomes the same API error" do
      body = %{"ok" => false, "error_code" => 403, "description" => "Forbidden: bot was blocked by the user"}

      assert {:error, %Error{code: 403, message: "Forbidden: bot was blocked by the user"}} =
               Adapter.response({:ok, %{status: 200, body: body}})
    end

    test "an ok false body without a code or a description is a status mismatch" do
      assert {:error, %Error{code: :response_status_not_match}} =
               Adapter.response({:ok, %{status: 200, body: %{ok: false}}})
    end

    test "a body that is not an envelope is a status mismatch" do
      assert {:error, %Error{code: :response_status_not_match}} =
               Adapter.response({:ok, %{status: 200, body: %{ok: true}}})
    end

    test "an error the adapter already classified is passed through" do
      error = %Error{code: :invalid_response_body, message: "not json"}

      assert {:error, ^error} = Adapter.response({:error, error})
    end

    test "a transport failure keeps its reason as the code" do
      assert {:error, %Error{code: :timeout, message: message}} = Adapter.response({:error, :timeout})
      assert message =~ "transport error"
    end

    test "a return in neither shape is an error instead of a raise" do
      returns = [
        {:ok, %{}},
        {:ok, nil},
        :unexpected,
        %{status: 200, body: %{ok: true, result: 1}}
      ]

      for return <- returns do
        assert {:error, %Error{code: :invalid_adapter_response}} = Adapter.response(return)
      end
    end
  end

  describe "the shipped adapters" do
    test "report the API error of an ok false response" do
      Application.put_env(:ex_gram, :base_url, serve(Jason.encode!(@forbidden)))

      for adapter <- @adapters do
        assert {:error, %Error{code: 403, message: "Forbidden: bot was blocked by the user"}} =
                 request(adapter)
      end
    end

    test "Req reports a body it cannot decode as a body error, not as a transport failure" do
      Application.put_env(:ex_gram, :base_url, serve(~s({"ok": tru)))

      assert {:error, %Error{code: :invalid_response_body, message: message}} = request(Adapter.Req)
      assert message =~ "could not be decoded"
    end

    test "Tesla reports a body it cannot decode as a body error, not as a transport failure" do
      Application.put_env(:ex_gram, :base_url, serve(~s({"ok": tru)))

      assert {:error, %Error{code: :invalid_response_body, message: message}} = request(Adapter.Tesla)
      assert message =~ "could not be decoded"
    end

    test "both adapters report an empty body as a body error" do
      Application.put_env(:ex_gram, :base_url, serve(""))

      for adapter <- @adapters do
        assert {:error, %Error{code: :invalid_response_body, message: message}} = request(adapter)
        assert message =~ "could not be decoded"
      end
    end

    test "Tesla reports a malformed text/plain body as a body error, like Req" do
      Application.put_env(:ex_gram, :base_url, serve(~s({"ok": tru), "text/plain"))

      assert {:error, %Error{code: :invalid_response_body, message: message}} = request(Adapter.Tesla)
      assert message =~ "could not be decoded"
    end

    test "Tesla decodes a JSON body sent as text/plain" do
      Application.put_env(
        :ex_gram,
        :base_url,
        serve(Jason.encode!(%{ok: true, result: %{message_id: 1}}), "text/plain", 200)
      )

      assert {:ok, %{message_id: 1}} = request(Adapter.Tesla)

      Application.put_env(:ex_gram, :base_url, serve(Jason.encode!(@forbidden), "text/plain"))

      assert {:error, %Error{code: 403, message: "Forbidden: bot was blocked by the user"}} =
               request(Adapter.Tesla)
    end

    test "adapter false is rejected instead of falling through" do
      assert {:error, %Error{code: :invalid_adapter}} = Adapter.resolve(adapter: false)

      configured = Application.get_env(:ex_gram, :adapter)
      Application.put_env(:ex_gram, :adapter, false)

      on_exit(fn ->
        if configured do
          Application.put_env(:ex_gram, :adapter, configured)
        else
          Application.delete_env(:ex_gram, :adapter)
        end
      end)

      assert {:error, %Error{code: :invalid_adapter}} = Adapter.resolve([])
    end

    test "the no adapter error names why each built-in adapter is unavailable" do
      configured = Application.get_env(:ex_gram, :adapter)
      Application.delete_env(:ex_gram, :adapter)

      on_exit(fn ->
        if configured do
          Application.put_env(:ex_gram, :adapter, configured)
        else
          Application.delete_env(:ex_gram, :adapter)
        end
      end)

      without_loaded([Req, Tesla], fn ->
        assert {:error, %Error{code: :no_adapter, message: message}} = Adapter.resolve([])

        assert message =~ "ExGram.Adapter.Req"
        assert message =~ "ExGram.Adapter.Tesla"
        assert message =~ "needs Req, which is not loaded"
        assert message =~ "needs Tesla, which is not loaded"
        assert message =~ "ExGram.Adapter.Req when Req is loaded"
        assert message =~ "ExGram.Adapter.Tesla when Tesla is loaded"
      end)
    end

    test "report a transport failure as a transport error" do
      Application.put_env(:ex_gram, :base_url, closed_url())

      for adapter <- @adapters do
        assert {:error, %Error{message: message}} = request(adapter)
        assert message =~ "transport error"
      end
    end
  end

  defp request(adapter), do: quiet(fn -> adapter.request(:post, "/sendMessage", %{}, []) end)

  # The Tesla middleware stack logs every exchange; keep the test output readable.
  defp quiet(fun) do
    {result, _log} = ExUnit.CaptureLog.with_log(fun)
    result
  end

  defp closed_url do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listen)
    :gen_tcp.close(listen)

    "http://127.0.0.1:#{port}"
  end

  defp serve(body, content_type \\ "application/json", status \\ 400) do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listen)

    spawn_link(fn -> accept(listen, body, content_type, status) end)
    on_exit(fn -> :gen_tcp.close(listen) end)

    "http://127.0.0.1:#{port}"
  end

  defp accept(listen, body, content_type, status) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        reply(socket, body, content_type, status)
        accept(listen, body, content_type, status)

      {:error, _} ->
        :ok
    end
  end

  # The canned body is sent as soon as the request starts arriving; the rest of the request
  # is drained afterwards so that closing the socket cannot discard the reply with a reset.
  defp reply(socket, body, content_type, status) do
    {:ok, _} = :gen_tcp.recv(socket, 0, 5_000)

    :gen_tcp.send(socket, [
      "HTTP/1.1 #{status} #{status_text(status)}\r\n",
      "content-type: #{content_type}\r\n",
      "content-length: #{byte_size(body)}\r\n",
      "connection: close\r\n\r\n",
      body
    ])

    :gen_tcp.shutdown(socket, :write)
    drain(socket)
  end

  defp status_text(200), do: "OK"
  defp status_text(_status), do: "Bad Request"

  defp drain(socket) do
    case :gen_tcp.recv(socket, 0, 5_000) do
      {:ok, _data} -> drain(socket)
      {:error, _} -> :ok
    end
  end
end
