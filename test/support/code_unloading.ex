defmodule ExGram.TestSupport.CodeUnloading do
  @moduledoc """
  Runs a block with modules taken off the code path.
  """

  @doc """
  Runs `fun` with `modules` unloaded and their beam directories off the code path.

  The code path is restored afterwards, even if `fun` raises.

  The adapter modules only exist when their dependency was present at compile time, so the
  way to test a machine without them is to take their beams off the code path.
  """
  def without_loaded(modules, fun) do
    dirs =
      modules
      |> Enum.map(&:code.which/1)
      |> Enum.reject(&(&1 in [:non_existing, :preloaded]))
      |> Enum.map(&(&1 |> to_string() |> Path.dirname() |> String.to_charlist()))
      |> Enum.uniq()

    Enum.each(dirs, &:code.del_path/1)

    Enum.each(modules, fn module ->
      :code.purge(module)
      :code.delete(module)
    end)

    try do
      fun.()
    after
      Enum.each(dirs, &:code.add_patha/1)
    end
  end
end
