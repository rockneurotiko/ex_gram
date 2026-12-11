defmodule StickerBot do
  @moduledoc false
  use ExGram.Bot, name: :sticker_bot

  alias ExGram.Model.InputSticker

  command("upload")
  command("set")
  command("mgmt")

  # a sticker from the user: log it, send it back by file_id
  def handle({:message, %{sticker: s} = msg}, cnt) do
    Lab.note(
      "sticker file_id=#{s.file_id} unique=#{s.file_unique_id} type=#{s.type} emoji=#{inspect(s.emoji)} " <>
        "set=#{inspect(s.set_name)} animated=#{inspect(s.is_animated)} video=#{inspect(s.is_video)} #{s.width}x#{s.height}"
    )

    r = ExGram.send_sticker(msg.chat.id, s.file_id, bot: bot_name(cnt))
    Lab.note("resend by file_id #{summ(r)}")
    answer(cnt, "got sticker emoji=#{s.emoji} type=#{s.type}")
  end

  # /upload <path>: the same file as {:file, path} and as {:file_content, ...}
  def handle({:command, :upload, msg}, cnt) do
    # The bot polls as itself, so anyone can message it; only the owner drives a command.
    if owner?(msg) do
      path = String.trim(msg.text)
      r1 = ExGram.send_sticker(msg.chat.id, {:file, path}, bot: bot_name(cnt))

      r2 =
        ExGram.send_sticker(msg.chat.id, {:file_content, File.read!(path), "up.webp"}, bot: bot_name(cnt))

      Lab.note("upload file=#{summ(r1)} content=#{summ(r2)}")
      answer(cnt, "upload #{tag(r1)} #{tag(r2)}")
    else
      answer(cnt, "upload refused")
    end
  end

  def handle({:command, :set, msg}, cnt) do
    name = String.trim(msg.text)
    r = ExGram.get_sticker_set(name, bot: bot_name(cnt))

    case r do
      {:ok, s} ->
        Lab.note(
          "get_sticker_set name=#{s.name} title=#{inspect(s.title)} type=#{s.sticker_type} count=#{length(s.stickers)}"
        )

        answer(cnt, "set name=#{s.name} count=#{length(s.stickers)}")

      e ->
        answer(cnt, "set ERR #{inspect(e)}")
    end
  end

  # /mgmt <png1> <png2>: the whole lifecycle of a throwaway set owned by the owner, cleaned up in every outcome
  def handle({:command, :mgmt, msg}, cnt) do
    if owner?(msg), do: mgmt(msg, cnt), else: answer(cnt, "mgmt refused")
  end

  def handle(_, cnt), do: cnt

  # The owner check is not guard-friendly, so the body sits in a private function.
  defp mgmt(msg, cnt) do
    [p1, p2] = String.split(msg.text)
    b = [bot: bot_name(cnt)]
    ExGram.delete_sticker_set(set_name(), b)

    try do
      nested(p1, p2, b)

      f1 = upload(p1, b)
      f2 = upload(p2, b)
      s1 = %InputSticker{sticker: f1, format: "static", emoji_list: ["🙂"]}
      s2 = %InputSticker{sticker: f2, format: "static", emoji_list: ["😀"]}

      step(
        "create_new_sticker_set",
        ExGram.create_new_sticker_set(owner(), set_name(), "Lab set", [s1], b)
      )

      first = fetch(b)
      step("get_sticker_set after create", {:ok, length(first.stickers)})
      step("add_sticker_to_set", ExGram.add_sticker_to_set(owner(), set_name(), s2, b))
      two = fetch(b)
      step("get_sticker_set after add", {:ok, Enum.map(two.stickers, & &1.emoji)})
      [a, c] = two.stickers
      step("set_sticker_position_in_set", ExGram.set_sticker_position_in_set(c.file_id, 0, b))
      moved = fetch(b)
      step("get_sticker_set after move", {:ok, Enum.map(moved.stickers, & &1.emoji)})
      step("set_sticker_set_title", ExGram.set_sticker_set_title(set_name(), "Lab set renamed", b))
      step("get_sticker_set after title", {:ok, fetch(b).title})
      step("delete_sticker_from_set", ExGram.delete_sticker_from_set(a.file_id, b))
      step("get_sticker_set after delete", {:ok, length(fetch(b).stickers)})
    rescue
      e -> Lab.note("step crashed #{Exception.message(e)}")
    after
      step("delete_sticker_set", ExGram.delete_sticker_set(set_name(), b))
      step("get_sticker_set after delete_sticker_set", set_name() |> ExGram.get_sticker_set(b) |> gone())
    end

    answer(cnt, "mgmt done")
  end

  # InputSticker documents {:file, path} and {:file_content, bin, name} in its sticker field: try both
  # as they are, each in its own set, and record what the library does with them
  defp nested(p1, p2, b) do
    for {label, file} <- [
          {"file_content", {:file_content, File.read!(p1), "a.png"}},
          {"file", {:file, p2}}
        ] do
      sticker = %InputSticker{sticker: file, format: "static", emoji_list: ["🙂"]}

      result =
        try do
          ExGram.create_new_sticker_set(owner(), nested_set(label), "Lab nested", [sticker], b)
        rescue
          e -> {:raised, e |> Exception.message() |> String.slice(0, 120)}
        end

      step("nested #{label} in InputSticker", result)
      # A name is not reusable right after a delete (add_sticker_to_set then answers STICKERSET_INVALID),
      # so each probe has a name of its own and the lifecycle set is created only once.
      step("cleanup nested #{label}", ExGram.delete_sticker_set(nested_set(label), b))
    end
  end

  defp nested_set(label), do: "lab_nested_" <> label <> "_by_" <> bot_username()

  # The driver passes the owner and the bot username it read from the credentials.
  # shortcut: an id is only known when a driver started the bot (harness.py exports
  # LAB_OWNER_ID); unset, blank or non-numeric fails closed, so owner/0 is nil then.
  # Set it by hand to run a bot by hand.
  defp owner do
    case System.get_env("LAB_OWNER_ID") do
      nil ->
        nil

      value ->
        case Integer.parse(String.trim(value)) do
          {owner_id, ""} -> owner_id
          _ -> nil
        end
    end
  end

  defp bot_username, do: System.fetch_env!("LAB_BOT_USERNAME")

  # The owner check is not guard-friendly, so it reads owner/0 in the body.
  defp owner?(%{from: %{id: id}}) when is_integer(id), do: owner() == id
  defp owner?(_msg), do: false
  defp set_name, do: "lab_sticker_by_" <> bot_username()

  defp upload(path, b) do
    {:ok, f} = ExGram.upload_sticker_file(owner(), {:file, path}, "static", b)
    step("upload_sticker_file", {:ok, f.file_id |> String.length() |> Kernel.>(10)})
    f.file_id
  end

  defp fetch(b) do
    {:ok, s} = ExGram.get_sticker_set(set_name(), b)
    s
  end

  # Only the specific missing-set answer proves the set is gone; any other error is a failure.
  defp gone({:error, %{message: "Bad Request: STICKERSET_INVALID" <> _}} = e), do: {:ok, "gone: #{inspect(e)}"}
  defp gone({:error, %{message: "Bad Request: STICKERSET_NOT_FOUND" <> _}} = e), do: {:ok, "gone: #{inspect(e)}"}
  defp gone(other), do: {:error, "still there: #{inspect(other)}"}

  defp step(label, result), do: Lab.note("step #{label}: #{inspect(result, limit: 8, printable_limit: 120)}")

  defp tag({:ok, _}), do: "ok"
  defp tag(_), do: "ERR"

  defp summ({:ok, m}), do: "ok sticker=#{inspect(m.sticker && m.sticker.file_unique_id)}"
  defp summ(e), do: "ERR #{inspect(e)}"

  defp bot_name(cnt), do: cnt.name
end
