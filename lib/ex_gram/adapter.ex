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
  loaded. When none of the built-in adapters can be used the error names the missing
  dependencies, so a misconfigured application fails at startup instead of on its first
  request.
  """
  @spec resolve(keyword()) :: {:ok, module()} | {:error, ExGram.Error.t()}
  def resolve(opts \\ []) do
    case Keyword.get(opts, :adapter) || ExGram.Config.get(:ex_gram, :adapter) do
      nil -> builtin_adapter()
      adapter -> {:ok, adapter}
    end
  end

  defp builtin_adapter do
    case Enum.find(@builtin_adapters, &usable?/1) do
      {adapter, _dependency} -> {:ok, adapter}
      nil -> {:error, %ExGram.Error{code: :no_adapter, message: no_adapter_message()}}
    end
  end

  defp usable?({adapter, dependency}) do
    Code.ensure_loaded?(dependency) and Code.ensure_loaded?(adapter)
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
