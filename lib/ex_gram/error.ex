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

  Both `error_code` and `description` must be present; a body without them is not a
  Bot API error, and the adapters report a status mismatch instead.

  `parameters` keeps the raw Bot API parameters in `metadata` and
  `retry_after` is lifted out of them so a rate-limited caller does not have to
  dig through the map.
  """
  @spec from_api_response(map()) :: t()
  def from_api_response(%{error_code: error_code, description: description} = body) do
    parameters = response_parameters(body)

    %__MODULE__{
      code: error_code,
      message: description,
      metadata: %{parameters: parameters},
      retry_after: retry_after(parameters)
    }
  end

  defp response_parameters(%{parameters: parameters}) do
    case ExGram.Cast.cast(parameters, {:array, ExGram.Model.ResponseParameters}) do
      {:ok, parameters} -> parameters
      _ -> []
    end
  end

  defp response_parameters(_), do: []

  defp retry_after(parameters) when is_map(parameters) do
    case Map.get(parameters, :retry_after) do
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
