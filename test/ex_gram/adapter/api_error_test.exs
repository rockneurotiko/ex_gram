defmodule ExGram.Adapter.ApiErrorTest do
  # Both adapters read the base URL from the application environment, so these
  # tests cannot run concurrently with anything that reconfigures it.
  use ExUnit.Case, async: false

  @adapters [ExGram.Adapter.Req, ExGram.Adapter.Tesla]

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

  test "both adapters surface the flood control retry hint" do
    base_url =
      serve(
        Jason.encode!(%{
          ok: false,
          error_code: 429,
          description: "Too Many Requests: retry after 30",
          parameters: %{retry_after: 30}
        })
      )

    Application.put_env(:ex_gram, :base_url, base_url)

    for adapter <- @adapters do
      assert {:error, %ExGram.Error{} = error} = request(adapter)

      assert error.retry_after == 30
      assert error.code == 429
      assert error.message == "Too Many Requests: retry after 30"
      assert error.metadata == %{parameters: %{retry_after: 30}}
    end
  end

  test "both adapters leave the hint empty and the metadata untouched without parameters" do
    base_url = serve(Jason.encode!(%{ok: false, error_code: 403, description: "Forbidden"}))

    Application.put_env(:ex_gram, :base_url, base_url)

    for adapter <- @adapters do
      assert {:error, %ExGram.Error{} = error} = request(adapter)

      assert error.retry_after == nil
      assert error.code == 403
      assert error.message == "Forbidden"
      assert error.metadata == %{parameters: []}
    end
  end

  test "the hint reaches a caller of the public API on every adapter" do
    base_url =
      serve(
        Jason.encode!(%{
          ok: false,
          error_code: 429,
          description: "Too Many Requests: retry after 30",
          parameters: %{retry_after: 30}
        })
      )

    Application.put_env(:ex_gram, :base_url, base_url)

    for adapter <- @adapters do
      assert {:error, %ExGram.Error{} = error} = quiet(fn -> ExGram.get_me(adapter: adapter) end)

      assert error.retry_after == 30
      assert error.metadata.method == "getMe"
      assert error.metadata.parameters == %{retry_after: 30}
    end
  end

  test "a failure body without a code or description is a status mismatch, not a raise" do
    base_url = serve(Jason.encode!(%{ok: false}))

    Application.put_env(:ex_gram, :base_url, base_url)

    for adapter <- @adapters do
      assert {:error, %ExGram.Error{code: :response_status_not_match}} = request(adapter)
    end
  end

  test "defaults to no retry hint" do
    fields = Map.from_struct(%ExGram.Error{})

    assert Map.has_key?(fields, :retry_after)
    assert fields.retry_after == nil
  end

  defp request(adapter), do: quiet(fn -> adapter.request(:post, "/sendMessage", %{}, []) end)

  # The Tesla middleware stack logs every exchange; keep the test output readable.
  defp quiet(fun) do
    {result, _log} = ExUnit.CaptureLog.with_log(fun)
    result
  end

  defp serve(body) do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, packet: :raw, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listen)

    spawn_link(fn -> accept_loop(listen, body) end)
    on_exit(fn -> :gen_tcp.close(listen) end)

    "http://127.0.0.1:#{port}"
  end

  defp accept_loop(listen, body) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        serve_request(socket, body)
        accept_loop(listen, body)

      {:error, _} ->
        :ok
    end
  end

  defp serve_request(socket, body) do
    read_request(socket, "")

    :gen_tcp.send(socket, [
      "HTTP/1.1 400 Bad Request\r\n",
      "content-type: application/json\r\n",
      "content-length: #{byte_size(body)}\r\n",
      "connection: close\r\n\r\n",
      body
    ])

    :gen_tcp.close(socket)
  end

  defp read_request(socket, acc) do
    case :gen_tcp.recv(socket, 0, 5_000) do
      {:ok, data} ->
        acc = acc <> data

        if String.contains?(acc, "\r\n\r\n") do
          [head, rest] = String.split(acc, "\r\n\r\n", parts: 2)
          discard_body(socket, rest, content_length(head))
        else
          read_request(socket, acc)
        end

      {:error, _} ->
        :ok
    end
  end

  defp content_length(head) do
    case Regex.run(~r/content-length:\s*(\d+)/i, head) do
      [_, length] -> String.to_integer(length)
      _ -> 0
    end
  end

  defp discard_body(_socket, rest, length) when byte_size(rest) >= length, do: :ok

  defp discard_body(socket, rest, length) do
    case :gen_tcp.recv(socket, length - byte_size(rest), 5_000) do
      {:ok, data} -> discard_body(socket, rest <> data, length)
      {:error, _} -> :ok
    end
  end
end
