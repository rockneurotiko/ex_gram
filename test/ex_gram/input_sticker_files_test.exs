defmodule ExGram.InputStickerFilesTest do
  @moduledoc """
  File uploads inside InputSticker parameters (create_new_sticker_set, add_sticker_to_set).
  """

  use ExUnit.Case, async: true

  alias ExGram.Model.InputSticker

  @token "test_token_123"

  setup {ExGram.Test, :verify_on_exit!}

  defp last_body, do: ExGram.Test.get_calls() |> List.last() |> elem(2)

  test "add_sticker_to_set uploads a {:file_content, ...} sticker as an attachment" do
    ExGram.Test.expect(:add_sticker_to_set, true)
    sticker = %InputSticker{sticker: {:file_content, "png-bytes", "s.png"}, format: "static", emoji_list: ["x"]}

    assert {:ok, true} = ExGram.add_sticker_to_set(1, "set_by_bot", sticker, token: @token)

    body = last_body()
    assert %{"sticker" => "attach://sticker_0_sticker"} = decoded(body, :sticker)
    assert {"sticker_0_sticker", "png-bytes"} in file_parts(body)
  end

  test "create_new_sticker_set uploads each sticker of the list with its own attachment" do
    ExGram.Test.expect(:create_new_sticker_set, true)

    stickers = [
      %InputSticker{sticker: {:file_content, "one", "1.png"}, format: "static", emoji_list: ["a"]},
      %InputSticker{sticker: "existing_file_id", format: "static", emoji_list: ["b"]},
      %InputSticker{sticker: {:file_content, "three", "3.png"}, format: "static", emoji_list: ["c"]}
    ]

    assert {:ok, true} = ExGram.create_new_sticker_set(1, "set_by_bot", "Set", stickers, token: @token)

    body = last_body()
    refs = body |> decoded(:stickers) |> Enum.map(& &1["sticker"])
    assert refs == ["attach://stickers_0_sticker", "existing_file_id", "attach://stickers_2_sticker"]
    assert {"stickers_0_sticker", "one"} in file_parts(body)
    assert {"stickers_2_sticker", "three"} in file_parts(body)
  end

  defp decoded(body, key) do
    {:multipart, parts} = body
    {_, json} = List.keyfind(parts, Atom.to_string(key), 0)
    ExGram.Encoder.decode!(json)
  end

  defp file_parts({:multipart, parts}) do
    for {:file_content, name, content, _filename} <- parts, do: {name, content}
  end
end
