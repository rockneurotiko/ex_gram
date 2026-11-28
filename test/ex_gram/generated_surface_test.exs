defmodule ExGram.GeneratedSurfaceTest do
  use ExUnit.Case, async: true

  alias ExGram.Macros.Helpers

  @generated_file "lib/ex_gram.ex"
  @expected_methods 194
  @expected_models 396
  @expected_unions 29

  setup_all do
    %{methods: methods, models: models, unions: unions} = declarations()
    %{methods: methods, models: models, unions: unions}
  end

  test "the generated region declares the expected number of methods, models and unions", %{
    methods: methods,
    models: models,
    unions: unions
  } do
    assert length(methods) == @expected_methods
    assert length(models) == @expected_models
    assert unions == @expected_unions
  end

  test "every declared method and its bang twin is exported", %{methods: methods} do
    exported = ExGram.__info__(:functions)

    for {name, arity} <- methods do
      assert {name, arity} in exported
      assert {:"#{name}!", arity} in exported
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
      |> Macro.prewalk({[], [], 0}, fn
        {:method, _, [_, name, params, _, _]} = node, {methods, models, unions} ->
          {node, {[{method_name(name), arity(params)} | methods], models, unions}}

        {:model, _, [name, _, _]} = node, {methods, models, unions} ->
          {node, {methods, [model_name(name) | models], unions}}

        {:union_type, _, _} = node, {methods, models, unions} ->
          {node, {methods, models, unions + 1}}

        node, acc ->
          {node, acc}
      end)

    %{methods: methods, models: models, unions: unions}
  end

  defp generated_region(source) do
    [_, after_start] = String.split(source, "# START AUTO GENERATED")
    [region, _] = String.split(after_start, "# END AUTO GENERATED")
    region
  end

  defp method_name(name), do: name |> Macro.underscore() |> String.to_atom()

  defp model_name({:__aliases__, _, parts}), do: List.last(parts)

  # Same rule as the `method/5` macro: one arity for the mandatory parameters plus
  # the options list.
  defp arity(params) do
    {mandatory, _body} = params |> Helpers.analyze_params() |> Helpers.mandatory_parameters()
    length(mandatory) + 1
  end
end
