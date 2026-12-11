defmodule ExGram.Adapter do
  @moduledoc """
  Behaviour for HTTP adapters.

  ExGram ships with three adapters:
  - `ExGram.Adapter.Req` - Recommended, uses Req
  - `ExGram.Adapter.Tesla` - Uses Tesla with configurable middleware
  - `ExGram.Adapter.Test` - For testing, see [Testing guide](testing.md)

  Implement this behaviour to create a custom adapter.

  `response/1` classifies the result of an HTTP exchange, so the mapping from a
  response to a result lives in one place.
  """

  @type verb :: :post | :get
  @type path :: String.t()
  @type body :: map() | list()
  @type result_request :: {:ok, term()} | {:error, ExGram.Error.t()}

  @callback request(verb, path, body, keyword) :: result_request

  # An adapter is only compiled when its optional dependency was present, so each built-in
  # candidate is paired with the dependency module it needs to work.
  @builtin_adapters [{ExGram.Adapter.Req, Req}, {ExGram.Adapter.Tesla, Tesla}]

  @doc """
  Resolves the HTTP adapter to use.

  The adapter of the call wins, then the `:ex_gram, :adapter` configuration, then
  `ExGram.Adapter.Req` when Req is loaded, then `ExGram.Adapter.Tesla` when Tesla is
  loaded.

  A named adapter has to be a loaded module exporting `request/4`, the behaviour's only
  callback. One that is not is rejected with an `ExGram.Error` instead of being handed to
  the caller, so a misconfigured application fails at startup instead of on its first
  request. When none of the built-in adapters can be used the error names the missing
  dependencies. Passing `adapter: false` (per call or in the configuration) is rejected
  the same way, as `:invalid_adapter`, rather than falling through to the next source;
  only an absent or `nil` adapter means "not chosen here".
  """
  @spec resolve(keyword()) :: {:ok, module()} | {:error, ExGram.Error.t()}
  def resolve(opts \\ []) do
    case fetch_adapter(opts) do
      nil -> builtin_adapter()
      adapter -> validate(adapter)
    end
  end

  # A present `adapter: false` is a choice, not an absence: it is validated (and
  # rejected) like any other non-module, instead of falling through to the
  # configured or built-in adapter. Only a missing key or an explicit `nil`
  # means "not chosen here", so the configuration is consulted next.
  defp fetch_adapter(opts) do
    case Keyword.fetch(opts, :adapter) do
      {:ok, nil} -> ExGram.Config.get(:ex_gram, :adapter)
      {:ok, adapter} -> adapter
      :error -> ExGram.Config.get(:ex_gram, :adapter)
    end
  end

  defp validate(adapter) when is_atom(adapter) do
    cond do
      not Code.ensure_loaded?(adapter) ->
        {:error, invalid_adapter(adapter, "is not a loaded module")}

      not function_exported?(adapter, :request, 4) ->
        {:error, invalid_adapter(adapter, "does not export request/4")}

      true ->
        {:ok, adapter}
    end
  end

  defp validate(adapter), do: {:error, invalid_adapter(adapter, "is not a module")}

  defp invalid_adapter(adapter, reason) do
    %ExGram.Error{
      code: :invalid_adapter,
      message:
        "The adapter #{inspect(adapter)} #{reason}. An adapter is a loaded module exporting " <>
          "request/4, like ExGram.Adapter.Req, ExGram.Adapter.Tesla or ExGram.Adapter.Test. " <>
          "Set it with config :ex_gram, adapter: MyAdapter or pass adapter: MyAdapter to the call."
    }
  end

  defp builtin_adapter do
    case Enum.find(@builtin_adapters, &usable?/1) do
      {adapter, _dependency} -> {:ok, adapter}
      nil -> {:error, %ExGram.Error{code: :no_adapter, message: no_adapter_message()}}
    end
  end

  defp usable?({adapter, dependency}) do
    Code.ensure_loaded?(dependency) and Code.ensure_loaded?(adapter) and
      function_exported?(adapter, :request, 4)
  end

  defp no_adapter_message do
    unavailable =
      Enum.map_join(@builtin_adapters, ", ", fn {adapter, dependency} ->
        "#{inspect(adapter)}: #{unavailable_reason(adapter, dependency)}"
      end)

    "No HTTP adapter available: #{unavailable}. The adapter is " <>
      "resolved from the :adapter option of the call, then the :ex_gram, :adapter configuration, " <>
      "then ExGram.Adapter.Req when Req is loaded, then ExGram.Adapter.Tesla when Tesla is " <>
      "loaded. Add the dependency of the adapter you want or configure one with " <>
      "config :ex_gram, adapter: MyAdapter."
  end

  # Only called when no candidate is usable, so reaching the last clause means the
  # adapter module loaded but does not export request/4.
  defp unavailable_reason(adapter, dependency) do
    cond do
      not Code.ensure_loaded?(dependency) ->
        "needs #{inspect(dependency)}, which is not loaded"

      not Code.ensure_loaded?(adapter) ->
        "#{inspect(adapter)} is not loaded"

      true ->
        "does not export request/4"
    end
  end

  @doc """
  Classifies the result of an HTTP exchange into the adapter's result.

  An adapter hands over what its HTTP client returned, in one of three shapes:

    - `{:ok, response}`, where the response carries `:status` and `:body`. `Req.Response`
      and `Tesla.Env` both do, and nothing else is asked of it, so no adapter has to
      reshape the other's struct.
    - `{:error, %ExGram.Error{}}` when the adapter already knows what went wrong, as Req
      does with a body it could not decode, reporting `:invalid_response_body`.
    - `{:error, reason}` for a transport failure, which keeps the reason as its code.

  A success has to be a 2xx status with a body whose `ok` field is true, so a body that
  says `ok: false` is never read as success: with Telegram's `error_code` and
  `description` it becomes that API error, and anything else unreadable becomes
  `:response_status_not_match`. A term in none of the three shapes becomes
  `:invalid_adapter_response` instead of a match error.

  A body the encoder cannot render still raises, so an adapter that hands over an
  arbitrary term as a body crashes the caller instead of getting a
  `:response_status_not_match` error.
  """
  @spec response(term()) :: result_request
  def response({:ok, %{status: status, body: body}}), do: classify(status, body)
  def response({:error, %ExGram.Error{} = error}), do: {:error, error}
  def response({:error, reason}), do: {:error, transport_error(reason)}
  def response(other), do: {:error, invalid_response(other)}

  defp classify(status, %{ok: true, result: result}) when status in 200..299, do: {:ok, result}

  defp classify(_status, %{ok: false, error_code: _, description: _} = body) do
    {:error, ExGram.Error.from_api_response(body)}
  end

  # A custom adapter may hand over a raw JSON map, so an error envelope keyed by
  # strings classifies as the same API error as its atom-keyed twin.
  defp classify(_status, %{"ok" => false, "error_code" => _, "description" => _} = body) do
    {:error, ExGram.Error.from_api_response(body)}
  end

  defp classify(_status, body) do
    {:error, %ExGram.Error{code: :response_status_not_match, message: encode(body)}}
  end

  defp transport_error(reason) do
    %ExGram.Error{code: reason, message: "transport error: #{inspect(reason)}"}
  end

  defp invalid_response(return) do
    %ExGram.Error{
      code: :invalid_adapter_response,
      message:
        "The adapter returned #{inspect(return)}, which is neither {:ok, response} nor " <>
          "{:error, reason}"
    }
  end

  def encode(%{__struct__: _} = x) do
    x
    |> Map.from_struct()
    |> ExGram.Adapter.filter_map()
    |> ExGram.Encoder.encode!()
  end

  def encode(x) when is_map(x) or is_list(x), do: ExGram.Encoder.encode!(x)
  def encode(x), do: x

  def filter_map(%{__struct__: _} = m) do
    m |> Map.from_struct() |> filter_map()
  end

  def filter_map(m) when is_map(m) do
    m
    |> Enum.filter(fn {_key, value} -> not is_nil(value) end)
    |> Map.new(fn {key, value} ->
      cond do
        is_list(value) -> {key, Enum.map(value, &filter_map/1)}
        is_map(value) -> {key, filter_map(value)}
        true -> {key, value}
      end
    end)
  end

  def filter_map(m) when is_list(m), do: Enum.map(m, &filter_map/1)
  def filter_map(m), do: m
end
