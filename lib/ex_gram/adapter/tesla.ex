if Code.ensure_loaded?(Tesla) do
  defmodule ExGram.Adapter.Tesla.WireBody do
    @moduledoc false

    # Stamps the still-encoded response body onto the env before the JSON
    # middleware decodes it, so the adapter can tell a zero-byte body from a
    # decoded JSON scalar such as "" or null, which decode to "" and nil.
    @behaviour Tesla.Middleware

    @impl Tesla.Middleware
    def call(env, next, _opts) do
      case Tesla.run(env, next) do
        {:ok, %Tesla.Env{} = resp_env} ->
          private = Map.put(resp_env.private, :wire_body, resp_env.body)
          {:ok, %{resp_env | private: private}}

        other ->
          other
      end
    end
  end

  defmodule ExGram.Adapter.Tesla do
    @moduledoc """
    HTTP adapter that uses [Tesla](https://hexdocs.pm/tesla) for Telegram Bot API requests.

    This adapter supports multiple HTTP clients (Hackney, Finch, Gun, Mint, Httpc, Ibrowse)
    and provides configurable middleware support.

    See `ExGram.Adapter` behaviour for more details.
    """

    @behaviour ExGram.Adapter

    alias Tesla.Adapter.Hackney
    alias Tesla.Middleware.JSON

    require Logger

    @base_url "https://api.telegram.org"

    def middlewares do
      [
        {Tesla.Middleware.BaseUrl, ExGram.Config.get(:ex_gram, :base_url, @base_url)},
        {Tesla.Middleware.Headers, [{"Content-Type", "application/json"}]},
        {Tesla.Middleware.Logger, ExGram.Config.get(:ex_gram, Tesla.Middleware.Logger, level: :info)},
        {
          JSON,
          decode: &__MODULE__.custom_decode/1, encode: &__MODULE__.custom_encode/1
        },
        __MODULE__.WireBody
      ]
    end

    def custom_encode(x), do: ExGram.Encoder.encode(x)
    def custom_decode(x), do: ExGram.Encoder.decode(x, keys: :atoms)

    @impl ExGram.Adapter
    def request(verb, path, body, _opts) do
      body = encode_body(body)

      verb
      |> do_request(path, body)
      |> handle_result()
      |> ExGram.Adapter.response()
    end

    # The JSON middleware reports a body it could not decode as a transport-shaped
    # error tuple. Reporting it the way the Req adapter does, with the same code
    # and message, keeps a decode failure from looking like a connection failure.
    defp handle_result({:error, {JSON, :decode, reason}}) do
      {:error, decode_error(reason)}
    end

    # The JSON middleware skips an empty body instead of decoding it, so it would
    # reach the classifier as an empty string. Decoding it here gives it the same
    # outcome the Req adapter gives an undecodable body.
    defp handle_result({:ok, %Tesla.Env{body: body} = env}) when body in ["", nil] do
      if decoded_scalar?(env) do
        {:ok, env}
      else
        reason =
          case ExGram.Encoder.decode("", keys: :atoms) do
            {:error, reason} -> reason
            _ -> "empty response body"
          end

        {:error, decode_error(reason)}
      end
    end

    # A binary body reaches here when the JSON middleware left it encoded, or when it
    # already decoded it to a string. For a JSON content type the middleware has done
    # the decoding (and reported any failure through the tuple clause above), so the
    # body passes to the classifier untouched: decoding a JSON string scalar such as
    # "123" a second time would turn it into a number, and "foo" into a bogus body
    # error. For a non-JSON content type the middleware skips decoding, so decoding
    # here gives the Req adapter's outcome: a decoded body is classified as usual and
    # an undecodable one is a body error. A non-binary body falls through untouched.
    defp handle_result({:ok, %Tesla.Env{body: body} = env}) when is_binary(body) do
      if json_content_type?(env) do
        {:ok, env}
      else
        case custom_decode(body) do
          {:ok, decoded} -> {:ok, %{env | body: decoded}}
          {:error, reason} -> {:error, decode_error(reason)}
        end
      end
    end

    defp handle_result(result), do: result

    # "" and nil reach the empty-body clause above both from an empty wire
    # body, which the JSON middleware skips, and from the JSON scalars "" and
    # null, which it decodes. WireBody kept the wire body: only the empty wire
    # body is a decode error, a decoded scalar goes to the classifier.
    defp decoded_scalar?(env) do
      wire_body = env.private[:wire_body]
      wire_body not in ["", nil]
    end

    # The content types the JSON middleware decodes responses for, matched the
    # way the middleware matches them: the header name must be exactly
    # "content-type" (as Tesla.get_header/2 looks it up, string comparison on
    # the name as-is with no downcasing), and the value, trimmed and downcased,
    # must start with one of them, up to any parameter such as a charset.
    defp json_content_type?(env) do
      Enum.any?(env.headers, fn {name, value} ->
        name == "content-type" and json_value?(value)
      end)
    end

    defp json_value?(value) do
      normalized = value |> to_string() |> String.trim_leading() |> String.downcase()
      Enum.any?(["application/json", "text/javascript"], &String.starts_with?(normalized, &1))
    end

    defp decode_error(reason) do
      %ExGram.Error{
        code: :invalid_response_body,
        message: "The response body could not be decoded: #{inspect(reason)}"
      }
    end

    defp new do
      Tesla.client(middlewares() ++ custom_middlewares(), http_adapter())
    end

    defp do_request(:get, path, body) do
      do_request(:post, path, body)
    end

    defp do_request(:post, path, body) do
      Tesla.post(new(), path, body, opts: opts())
    end

    defp encode_body(body) when is_map(body) do
      Map.new(body, fn {key, value} -> {key, ExGram.Adapter.encode(value)} end)
    end

    defp encode_body({:multipart, parts}) do
      mp = Tesla.Multipart.add_content_type_param(Tesla.Multipart.new(), "charset=utf-8")
      Enum.reduce(parts, mp, &add_multipart_part/2)
    end

    defp add_multipart_part({:file, name, path}, mp) do
      Tesla.Multipart.add_file(mp, path, name: name)
    end

    defp add_multipart_part({:file_content, name, content, filename}, mp) do
      Tesla.Multipart.add_file_content(mp, content, filename, name: name)
    end

    defp add_multipart_part({name, value}, mp) do
      Tesla.Multipart.add_field(mp, name, value)
    end

    defp http_adapter, do: Application.get_env(:tesla, :adapter) || Hackney

    defp opts, do: [adapter: adapter_opts()]

    defp adapter_opts do
      adapter_module =
        case http_adapter() do
          module when is_atom(module) -> module
          {module, _opts} -> module
          _ -> nil
        end

      adapter_opts(adapter_module)
    end

    defp adapter_opts(Hackney) do
      [connect_timeout: 20_000, timeout: 60_000, recv_timeout: 60_000]
    end

    defp adapter_opts(Tesla.Adapter.Finch) do
      [pool_timeout: 20_000, receive_timeout: 60_000]
    end

    defp adapter_opts(Tesla.Adapter.Gun) do
      [connect_timeout: 20_000, timeout: 60_000]
    end

    defp adapter_opts(Tesla.Adapter.Mint) do
      [timeout: 60_000]
    end

    defp adapter_opts(Tesla.Adapter.Httpc) do
      [connect_timeout: 20_000, timeout: 60_000]
    end

    defp adapter_opts(Tesla.Adapter.Ibrowse) do
      [connect_timeout: 20_000, timeout: 60_000]
    end

    defp adapter_opts(_), do: []

    defp format_middleware({m, f, a}) do
      case apply(m, f, a) do
        {_, _} = middleware -> {:ok, middleware}
        _ -> :error
      end
    end

    defp format_middleware({_, _} = mf), do: {:ok, mf}
    defp format_middleware(_), do: :error

    defp custom_middlewares do
      middlewares = Application.get_env(:ex_gram, __MODULE__, [])[:middlewares] || []

      middlewares
      |> Enum.reduce([], fn elem, acc ->
        case format_middleware(elem) do
          {:ok, middleware} ->
            [middleware | acc]

          :error ->
            Logger.warning("Discarded, element is not a middleware: #{inspect(elem)}")
            acc
        end
      end)
      |> Enum.reverse()
    end
  end
end
