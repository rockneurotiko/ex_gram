defmodule ExGram.Error do
  @moduledoc """
  Error struct for representing errors in ExGram.

  Can represent both errors returned by Telegram (API errors with codes and descriptions)
  and errors that occur within the library itself.

  Implements the `Exception` behaviour.
  """
  @type t :: %__MODULE__{
          code: number | atom,
          message: String.t() | any,
          metadata: any,
          retry_after: non_neg_integer() | nil
        }
  defexception [:code, :message, :metadata, retry_after: nil]

  @doc """
  Builds the error for a response in which the Bot API reported `ok: false`.

  `error_code`, `description` and `parameters` may be keyed by atom or by string,
  since an adapter may hand over a raw JSON map instead of one decoded with atom
  keys. Both `error_code` and `description` must be present; a body without them
  is not a Bot API error. Such a body still returns an error here, with code
  `:invalid_api_response`, instead of raising, so a caller classifying an API
  error response never crashes on an unexpected shape.

  `parameters` keeps the raw Bot API parameters in `metadata` and
  `retry_after` is lifted out of them so a rate-limited caller does not have to
  dig through the map. It is read under either key spelling and only counts
  when it is a non-negative integer.
  """
  @spec from_api_response(term()) :: t()
  def from_api_response(body) when is_map(body) do
    error_code = fetch_key(body, :error_code)
    description = fetch_key(body, :description)

    if is_nil(error_code) or is_nil(description) do
      invalid_api_response(body)
    else
      parameters = response_parameters(body)

      %__MODULE__{
        code: error_code,
        message: description,
        metadata: %{parameters: parameters},
        retry_after: retry_after(parameters)
      }
    end
  end

  def from_api_response(body), do: invalid_api_response(body)

  defp invalid_api_response(body) do
    %__MODULE__{
      code: :invalid_api_response,
      message: "Invalid API error response: #{inspect(body)}"
    }
  end

  defp fetch_key(map, key) do
    case Map.fetch(map, key) do
      {:ok, value} -> value
      :error -> Map.get(map, Atom.to_string(key))
    end
  end

  defp response_parameters(body) do
    case fetch_key(body, :parameters) do
      nil ->
        []

      parameters ->
        case ExGram.Cast.cast(parameters, {:array, ExGram.Model.ResponseParameters}) do
          {:ok, parameters} -> parameters
          _ -> []
        end
    end
  end

  defp retry_after(parameters) when is_map(parameters) do
    case fetch_key(parameters, :retry_after) do
      seconds when is_integer(seconds) and seconds >= 0 -> seconds
      _ -> nil
    end
  end

  defp retry_after(_), do: nil

  @impl true
  def message(%__MODULE__{message: nil, code: code}), do: "ExGram error (code: #{inspect(code)})"
  def message(%__MODULE__{message: msg}) when is_binary(msg), do: msg
  def message(%__MODULE__{message: msg}), do: inspect(msg)
end
