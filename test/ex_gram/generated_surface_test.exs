defmodule ExGram.GeneratedSurfaceTest do
  use ExUnit.Case, async: true

  @generated_file Path.expand("../../lib/ex_gram.ex", __DIR__)
  @start_marker "# START AUTO GENERATED"
  @end_marker "# END AUTO GENERATED"
  @expected_methods 194
  @expected_models 396
  @expected_unions 29

  setup_all do
    declarations()
  end

  test "the generated region declares the expected number of methods, models and unions", %{
    methods: methods,
    models: models,
    unions: unions
  } do
    assert length(methods) == @expected_methods
    assert models == @expected_models
    assert unions == @expected_unions
  end

  test "every declared method and its bang twin is exported", %{methods: methods} do
    exported = ExGram.__info__(:functions)

    for {name, arity} <- methods, name <- [name, :"#{name}!"], arity <- [arity, arity - 1] do
      assert {name, arity} in exported, "#{name}/#{arity} is not exported by ExGram"
    end
  end

  # The declarations in the generated region are the generator's own output, so the
  # expectations follow a Bot API bump instead of naming methods by hand.
  defp declarations do
    {_ast, {methods, models, unions}} =
      @generated_file
      |> File.read!()
      |> generated_region()
      |> Code.string_to_quoted!()
      |> Macro.prewalk({[], 0, 0}, fn
        {:method, _, [_, name, params, _, _]} = node, {methods, models, unions} ->
          {node, {[{method_name(name), arity(params)} | methods], models, unions}}

        {:model, _, [_, _, _]} = node, {methods, models, unions} ->
          {node, {methods, models + 1, unions}}

        {:union_type, _, _} = node, {methods, models, unions} ->
          {node, {methods, models, unions + 1}}

        node, acc ->
          {node, acc}
      end)

    %{methods: methods, models: models, unions: unions}
  end

  defp generated_region(source) do
    case String.split(source, [@start_marker, @end_marker]) do
      [_, region, _] -> region
      _ -> flunk("#{@generated_file} has no #{@start_marker} / #{@end_marker} fence")
    end
  end

  defp method_name(name), do: name |> Macro.underscore() |> String.to_atom()

  # `method/5` takes the mandatory parameters plus an `options \\ []`, so each name is
  # exported at that arity and at the one below it.
  defp arity(params), do: Enum.count(params, &(not optional?(&1))) + 1

  defp optional?({:{}, _, [_, _, _, :optional]}), do: true
  defp optional?(_param), do: false
end
