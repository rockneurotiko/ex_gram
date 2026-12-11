if Code.ensure_loaded?(Req) do
  defmodule ExGram.Adapter.Req do
    @moduledoc """
    HTTP adapter that uses [Req](https://hexdocs.pm/req) for Telegram Bot API requests.

    This is the recommended HTTP adapter. It uses Finch under the hood for connection
    pooling and provides sensible defaults for long polling.

    See `ExGram.Adapter` behaviour for more details.
    """
    @behaviour ExGram.Adapter

    @base_url "https://api.telegram.org"

    @impl ExGram.Adapter
    def request(verb, path, body, opts) do
      req_opts = [
        method: coerce_verb(verb),
        url: path
      ]

      req_opts
      |> Req.Request.new()
      |> put_finch_options(opts)
      |> Req.Request.register_options([:base_url, :json, :form_multipart, :compressed])
      |> Req.Request.put_new_option(:compressed, true)
      |> Req.Request.put_new_option(:base_url, ExGram.Config.get(:ex_gram, :base_url, @base_url))
      |> put_body_option(body)
      |> Req.Steps.put_base_url()
      |> Req.Steps.compressed()
      |> Req.Request.append_request_steps(custom_encode: &custom_encode/1)
      |> Req.Request.append_response_steps(
        decompress_body: &Req.Steps.decompress_body/1,
        custom_decode: &custom_decode/1
      )
      |> Req.Request.run_request()
      |> handle_result()
    end

    defp put_finch_options(req, opts) do
      connect_options = [timeout: Keyword.get(opts, :connect_timeout, 30_000)]

      finch_options = [
        connect_options: connect_options,
        pool_timeout: Keyword.get(opts, :pool_timeout, 5_000),
        # High timeout, we use long polling
        receive_timeout: Keyword.get(opts, :receive_timeout, 60_000),
        finch: Keyword.get(opts, :finch)
      ]

      req
      |> Req.Request.register_options([:connect_options, :pool_timeout, :receive_timeout, :finch])
      |> Req.Request.merge_options(finch_options)
    end

    defp coerce_verb(:get), do: :post
    defp coerce_verb(verb), do: verb

    defp req_parts({:file, name, path}, parts) do
      parts ++ [{name, File.stream!(path, 2048)}]
    end

    defp req_parts({:file_content, name, content, filename}, parts) do
      parts ++ [{name, {content, filename: filename}}]
    end

    defp req_parts({name, value}, parts) do
      parts ++ [{name, value}]
    end

    defp put_body_option(req, {:multipart, parts}) do
      parts = Enum.reduce(parts, [], fn part, acc -> req_parts(part, acc) end)
      Req.Request.put_new_option(req, :form_multipart, parts)
    end

    defp put_body_option(req, body) when is_map(body) do
      Req.Request.put_new_option(req, :json, body)
    end

    defp custom_encode(request) do
      cond do
        data = request.options[:form_multipart] ->
          multipart = Req.Utils.encode_form_multipart(data)

          %{request | body: multipart.body}
          |> Req.Request.put_new_header("content-type", multipart.content_type)
          |> maybe_put_content_length(multipart.size)

        data = request.options[:json] ->
          %{request | body: ExGram.Adapter.encode(data)}
          |> Req.Request.put_new_header("Content-Type", "application/json")
          |> Req.Request.put_new_header("Accept", "application/json")

        true ->
          request
      end
    end

    defp maybe_put_content_length(req, nil), do: req

    defp maybe_put_content_length(req, size) do
      Req.Request.put_new_header(req, "content-length", Integer.to_string(size))
    end

    defp custom_decode({request, response}) do
      case ExGram.Encoder.decode(response.body, keys: :atoms) do
        {:ok, decoded} ->
          {request, put_in(response.body, decoded)}

        {:error, reason} ->
          {request, decode_error(reason)}
      end
    end

    # Req ends a body it could not decode in the same slot it reports an exception, so the
    # failure is already an ExGram error by the time the result is classified.
    defp decode_error(reason) do
      %ExGram.Error{
        code: :invalid_response_body,
        message: "The response body could not be decoded: #{inspect(reason)}"
      }
    end

    # Req pairs the request with either its response or the exception that ended the
    # exchange, so the pair is tagged for the classifier here.
    defp handle_result({_request, %Req.Response{} = response}) do
      ExGram.Adapter.response({:ok, response})
    end

    defp handle_result({_request, exception}) do
      ExGram.Adapter.response({:error, exception})
    end
  end
end
