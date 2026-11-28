defmodule ExGram.Adapter do
  @moduledoc """
  Behaviour for HTTP adapters.

  ExGram ships with three adapters:
  - `ExGram.Adapter.Req` - Recommended, uses Req
  - `ExGram.Adapter.Tesla` - Uses Tesla with configurable middleware
  - `ExGram.Adapter.Test` - For testing, see [Testing guide](testing.md)

  Implement this behaviour to create a custom adapter.
  """

  @type verb :: :post | :get
  @type path :: String.t()
  @type body :: map() | list()
  @type result_request :: {:ok, map} | {:error, ExGram.Error.t()}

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
  dependencies.
  """
  @spec resolve(keyword()) :: {:ok, module()} | {:error, ExGram.Error.t()}
  def resolve(opts \\ []) do
    case Keyword.get(opts, :adapter) || ExGram.Config.get(:ex_gram, :adapter) do
      nil -> builtin_adapter()
      adapter -> validate(adapter)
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
        "#{inspect(adapter)} needs #{inspect(dependency)}"
      end)

    "No HTTP adapter available: #{unavailable}, and none of them is loaded. The adapter is " <>
      "resolved from the :adapter option of the call, then the :ex_gram, :adapter configuration, " <>
      "then ExGram.Adapter.Req when Req is loaded, then ExGram.Adapter.Tesla when Tesla is " <>
      "loaded. Add the dependency of the adapter you want or configure one with " <>
      "config :ex_gram, adapter: MyAdapter."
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
