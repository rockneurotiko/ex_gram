defmodule Lab.Doctor do
  @moduledoc false
  # Preflight: every check runs on its own and reports instead of raising.
  # Checks that need the Telethon side (account id, username resolution) are added by lab/bin/doctor.

  alias Lab.Env

  defmodule ProbeBot do
    @moduledoc false
    use ExGram.Bot, name: :lab_doctor_probe

    def handle({:text, text, _}, cnt), do: answer(cnt, "probe: " <> text)
    def handle(_, cnt), do: cnt
  end

  @bot_fix "Create the bot with @BotFather, put its token in the env file."

  def run(opts \\ []) do
    probe? = "--probe" in opts
    file = Env.file()
    loaded = Env.load(file)

    keys = ~w(TEST_BOT_TOKEN TEST_SECRETARY_BOT_TOKEN TEST_API_ID TEST_API_HASH TEST_GROUP_ID TEST_CHANNEL_ID)
    present = Enum.filter(keys, &(System.get_env(&1) not in [nil, ""]))

    env_check =
      case loaded do
        :ok ->
          missing = ~w(TEST_BOT_TOKEN TEST_SECRETARY_BOT_TOKEN TEST_API_ID TEST_API_HASH) -- present

          check(
            "env_file",
            :required,
            missing == [],
            "#{file} lacks: #{Enum.join(missing, ", ")}",
            "Add the missing keys (see lab/SETUP.md).",
            :human,
            %{present_keys: present}
          )

        _ ->
          check(
            "env_file",
            :required,
            false,
            "env file #{file} does not exist",
            "Create it with the keys listed in lab/SETUP.md (or point LAB_ENV_FILE at one).",
            :human,
            %{present_keys: present}
          )
      end

    test = bot_checks(:test)
    sec = bot_checks(:secretary)
    same = same_bot(test, sec)
    {conn_checks, owner} = connection_checks(sec)
    ready? = Enum.all?([env_check] ++ test.checks ++ sec.checks ++ same ++ conn_checks, & &1.ok)
    probe = if probe?, do: [probe_check(test, sec, owner, ready?)], else: []

    checks =
      [env_check] ++
        test.checks ++ sec.checks ++ same ++ conn_checks ++ probe ++ chat_checks(test)

    failed = for %{ok: false, severity: "required"} = c <- checks, do: c.name
    warned = for %{ok: false, severity: "optional"} = c <- checks, do: c.name
    status = if failed != [], do: "failed", else: if(warned != [], do: "ok_with_warnings", else: "ok")

    {%{
       status: status,
       failed_required: failed,
       failed_optional: warned,
       checks: checks,
       info: %{
         test_bot: test.me && %{id: test.me.id, username: test.me.username},
         secretary: sec.me && %{id: sec.me.id, username: sec.me.username},
         business_owner_id: owner
       }
     }, if(failed == [], do: 0, else: 1)}
  end

  defp check(name, severity, ok, problem, fix, actor, extra \\ %{}) do
    base = %{name: name, ok: ok, severity: to_string(severity)}

    if ok do
      Map.merge(base, extra)
    else
      Map.merge(base, Map.merge(%{problem: problem, fix: fix, fix_by: to_string(actor)}, extra))
    end
  end

  defp err({:error, %{code: c, message: m}}), do: "#{c} #{m}"
  defp err({:error, e}), do: inspect(e)

  defp fix_token(who, {:error, %{code: 401}}),
    do:
      "#{Env.key(who)} was rejected by Telegram (401). Get a fresh token from @BotFather > the bot > API Token, update the env file."

  defp fix_token(who, _), do: "Check network access to api.telegram.org, then rerun. Token variable: #{Env.key(who)}."

  # getMe, webhook, then a getUpdates that doubles as the poller-conflict check and subscription reset.
  defp bot_checks(who) do
    n = to_string(who)
    var = Env.key(who)

    if System.get_env(var) in [nil, ""] do
      c = check("#{n}_token", :required, false, "#{var} is missing or empty", @bot_fix, :human)
      %{me: nil, checks: [c], who: who}
    else
      case ExGram.get_me(Lab.as(who)) do
        {:ok, %{is_bot: true} = me} ->
          ok = check("#{n}_token", :required, true, nil, nil, nil, %{id: me.id, username: me.username})
          rest = poll_checks(who, n)
          %{me: me, checks: [ok | rest], who: who}

        {:ok, _} ->
          c = check("#{n}_token", :required, false, "#{var} is not a bot token", @bot_fix, :human)
          %{me: nil, checks: [c], who: who}

        {:error, _} = e ->
          c = check("#{n}_token", :required, false, "getMe failed: #{err(e)}", fix_token(who, e), :human)
          %{me: nil, checks: [c], who: who}
      end
    end
  end

  defp poll_checks(who, n) do
    wh =
      case ExGram.get_webhook_info(Lab.as(who)) do
        {:ok, %{url: url}} when url not in [nil, ""] ->
          check(
            "#{n}_no_webhook",
            :required,
            false,
            "a webhook is set (#{URI.parse(url).host}); it blocks getUpdates polling",
            "Another deployment uses this bot. Use a dedicated bot pair; if the bot is really the lab's, run: lab/bin/lab call #{n} delete_webhook",
            :agent,
            %{webhook_set: true}
          )

        {:ok, _} ->
          check("#{n}_no_webhook", :required, true, nil, nil, nil)

        e ->
          check("#{n}_no_webhook", :required, false, "getWebhookInfo failed: #{err(e)}", "Rerun later.", :agent)
      end

    poll =
      if wh.ok do
        case Lab.drain(who) do
          {:ok, _} ->
            check("#{n}_not_polled_elsewhere", :required, true, nil, nil, nil, %{subscription_reset: true})

          {:error, %{code: 409}} ->
            check(
              "#{n}_not_polled_elsewhere",
              :required,
              false,
              "getUpdates conflict (409): another process polls this bot",
              "Stop the other poller (a leftover lab/bin/lab bot, an iex session, a deployed app) or use a different bot.",
              :agent
            )

          e ->
            check("#{n}_not_polled_elsewhere", :required, false, "getUpdates failed: #{err(e)}", "Rerun later.", :agent)
        end
      else
        check("#{n}_not_polled_elsewhere", :required, false, "not checked: webhook is set", wh.fix, :agent)
      end

    [wh, poll]
  end

  defp same_bot(%{me: %{id: a}}, %{me: %{id: a}}) do
    [
      check(
        "bots_differ",
        :required,
        false,
        "the secretary token is the same bot as the test bot",
        "Create a second bot in @BotFather for the secretary and set TEST_SECRETARY_BOT_TOKEN.",
        :human
      )
    ]
  end

  defp same_bot(%{me: a}, %{me: b}) when a != nil and b != nil,
    do: [check("bots_differ", :required, true, nil, nil, nil)]

  defp same_bot(_, _),
    do: [
      check(
        "bots_differ",
        :required,
        false,
        "not checked: a bot token is not usable",
        "Fix the token checks first.",
        :agent
      )
    ]

  defp connection_checks(%{me: nil}) do
    skip = "not checked: secretary token is not usable"
    {[check("secretary_business_mode", :required, false, skip, "Fix secretary_token first.", :agent)], nil}
  end

  defp connection_checks(%{me: me}) do
    mode =
      if me.can_connect_to_business,
        do: check("secretary_business_mode", :required, true, nil, nil, nil),
        else:
          check(
            "secretary_business_mode",
            :required,
            false,
            "can_connect_to_business is false",
            "In the BotFather mini app: this bot > Bot Settings > Secretary Mode: on.",
            :human
          )

    # the drain in bot_checks already recorded a pending business_connection update
    cid = Lab.cached_connection_id()

    if cid do
      case ExGram.get_business_connection(cid, Lab.as(:secretary)) do
        {:ok, c} ->
          rights = Map.get(c, :rights) || %{}
          reply? = Map.get(rights, :can_reply, Map.get(c, :can_reply))
          owner = c.user.id

          {[
             mode,
             check("business_connection", :required, true, nil, nil, nil, %{
               owner_id: owner,
               owner_username: c.user.username
             }),
             check(
               "business_connection_enabled",
               :required,
               c.is_enabled == true,
               "the connection is disabled",
               "Telegram Settings > Chat Automation > re-enable the bot, restricted to the test bot chat.",
               :human
             ),
             check(
               "business_can_reply",
               :required,
               reply? == true,
               "the connection cannot reply to chats",
               "Telegram Settings > Chat Automation > the bot > allow replying to messages.",
               :human
             ),
             check("bot_to_bot_mode", :optional, true, nil, nil, nil, %{
               note: "not readable from the API; rerun lab/bin/doctor --probe to verify with a real round trip"
             })
           ], owner}

        e ->
          {[
             mode,
             check(
               "business_connection",
               :required,
               false,
               "cached connection id rejected: #{err(e)}",
               "Delete lab/.state/business_connection_id and reconnect the secretary: Telegram Settings > Chat Automation.",
               :human
             )
           ], nil}
      end
    else
      {[
         mode,
         check(
           "business_connection",
           :required,
           false,
           "no business connection id cached and none pending",
           "Telegram Settings > Chat Automation > Add bot > the secretary, restricted to the test bot chat; then rerun.",
           :human
         )
       ], nil}
    end
  end

  defp probe_check(_test, _sec, _owner, false),
    do: probe_result(false, "not run: a check above failed", "Fix the failed checks first.", :agent)

  defp probe_check(%{me: nil}, _, _, _),
    do: probe_result(false, "not run: test bot token is not usable", "Fix the token checks first.", :agent)

  defp probe_check(_, _, nil, _),
    do: probe_result(false, "not run: no business connection", "Fix the business connection first.", :agent)

  defp probe_check(%{me: test}, _sec, _owner, _) do
    # delete_webhook: false keeps a webhook this bot may belong to another deployment: the
    # probe is a read-only round trip and must not remove anything it did not set.
    {:ok, pid} = ProbeBot.start_link(method: {:polling, delete_webhook: false}, token: Env.token(:test))
    Process.sleep(1500)
    tag = "lab-probe-#{System.unique_integer([:positive])}"

    result =
      with {:ok, _} <- Lab.say(tag),
           {:ok, msg} <- Lab.wait_reply(15_000) do
        if msg.text == "probe: " <> tag, do: :ok, else: {:error, "unexpected reply"}
      else
        {:error, :timeout} -> {:error, "no reply from @#{test.username} within 15s"}
        e -> {:error, err(e)}
      end

    Supervisor.stop(pid)

    case result do
      :ok ->
        probe_result(true, nil, nil, nil)

      {:error, why} ->
        probe_result(
          false,
          "round trip failed: #{why}",
          "Most likely Bot-to-Bot Communication Mode is off: BotFather mini app > secretary bot > Mode Settings > enable it. Also check the connection is restricted to, or includes, the test bot chat.",
          :human
        )
    end
  end

  defp probe_result(ok, problem, fix, actor), do: check("probe_round_trip", :optional, ok, problem, fix, actor)

  defp chat_checks(%{me: nil}), do: []

  defp chat_checks(%{me: me}) do
    for {var, kind} <- [{"TEST_GROUP_ID", :group}, {"TEST_CHANNEL_ID", :channel}],
        raw = System.get_env(var),
        raw not in [nil, ""] do
      chat_check(var, kind, raw, me.id)
    end
  end

  defp chat_check(var, kind, raw, bot_id) do
    name = String.downcase(var)

    case Integer.parse(raw) do
      {id, ""} ->
        with {:chat, {:ok, chat}} <- {:chat, ExGram.get_chat(id, Lab.as(:test))},
             {:member, {:ok, m}} <- {:member, ExGram.get_chat_member(id, bot_id, Lab.as(:test))} do
          type_ok = if kind == :channel, do: chat.type == "channel", else: chat.type in ["group", "supergroup"]
          admin? = m.status in ["administrator", "creator"]
          rights = for {k, true} <- Map.from_struct(m), String.starts_with?(to_string(k), "can_"), do: k

          cond do
            not type_ok ->
              check(
                name,
                :optional,
                false,
                "chat type is #{chat.type}, expected #{kind}",
                "Fix #{var}: it must be the id of a #{kind}.",
                :human
              )

            not admin? ->
              check(
                name,
                :optional,
                false,
                "bot is #{m.status} in the #{kind}, not an administrator",
                "Make the test bot an administrator of the #{kind} (human).",
                :human
              )

            true ->
              check(name, :optional, true, nil, nil, nil, %{type: chat.type, status: m.status, admin_rights: rights})
          end
        else
          {_, e} ->
            check(
              name,
              :optional,
              false,
              "#{var}: #{err(e)}",
              "Check the id (supergroups and channels look like -100123...) and add the test bot as an administrator (human).",
              :human
            )
        end

      _ ->
        check(
          name,
          :optional,
          false,
          "#{var} is not an integer chat id",
          "Use the numeric id, e.g. -1001234567890.",
          :human
        )
    end
  end
end
