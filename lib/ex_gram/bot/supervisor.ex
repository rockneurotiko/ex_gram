defmodule ExGram.Bot.Supervisor do
  @moduledoc """
  Bot supervisor that starts the `ExGram.Dispatcher` and Updates processes.

  This supervisor coordinates the lifecycle of a bot's core components: the dispatcher
  (which handles incoming updates) and the updates worker (which fetches or receives
  updates from Telegram via polling, webhooks, or test mode).

  See the [Polling and Webhooks guide](polling-and-webhooks.md) for more details about different updates methods and the [testing guide](testing.md) for using the test updates worker in your tests.

  The supervisor refuses to start when no HTTP adapter can be used, returning
  `{:error, %ExGram.Error{}}` instead of letting the first API call fail.

  The adapter is resolved per request, from the `adapter:` option of the call and then
  from `config :ex_gram, adapter: ...`, so a bot-level `adapter:` is not carried into the
  bot's own requests (`getMe`, `getUpdates`, the DSL answers). It is still validated at
  startup, together with the resolution those framework requests will really use, so a
  bot that cannot serve them is refused before it starts.

  The same happens when no bot token can be found. The token is read from the `token:`
  option of the bot and then from `config :ex_gram, token: ...`; only a non-blank string
  counts as a token, so `nil`, the empty string and a whitespace-only string are absent,
  and an absent option falls through to the configured token. A token in the option wins
  over one in the config, which lets a single application run several bots and still keep
  one configured default.
  """
  alias ExGram.Dispatcher

  def child_spec(opts, module) do
    %{
      id: opts[:id] || module,
      start: {ExGram.Bot.Supervisor, :start_link, [opts, module]},
      type: :supervisor,
      restart: :permanent,
      shutdown: 500
    }
  end

  def start_link(opts, module) do
    # A supervisor init/1 cannot return an error, so the configuration is checked before
    # starting. Both resolutions are checked: the bot's option for a typo, and the one the
    # framework requests will make, since they never carry the bot-level adapter.
    with {:ok, _adapter} <- ExGram.Adapter.resolve(opts),
         {:ok, _framework_adapter} <- ExGram.Adapter.resolve(Keyword.delete(opts, :adapter)),
         {:ok, token} <- resolve_token(opts) do
      supervisor_name = opts[:name] || Module.concat(module, Supervisor)
      params = opts |> Keyword.put(:token, token) |> Keyword.put(:module, module)
      Supervisor.start_link(__MODULE__, params, name: supervisor_name)
    end
  end

  def init(opts) do
    updates_method = Keyword.fetch!(opts, :method)
    token = Keyword.fetch!(opts, :token)
    module = Keyword.fetch!(opts, :module)
    name = Keyword.get(opts, :bot_name, module.name())

    {:ok, _} = Registry.register(Registry.ExGram, name, token)

    {updates_worker, updates_worker_opts} = updates_worker(updates_method)
    updates_worker_opts = Map.merge(updates_worker_opts, %{bot: name, token: token})

    extra_info = Keyword.get(opts, :extra_info, %{})
    dispatcher_init_opts = Keyword.take(opts, [:setup_commands, :handler_mode, :get_me])
    dispatcher_opts = Dispatcher.init_state(name, module, dispatcher_init_opts, extra_info)

    children =
      [
        {Dispatcher, dispatcher_opts},
        {updates_worker, updates_worker_opts}
      ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp resolve_token(opts) do
    sources = [Keyword.get(opts, :token), ExGram.Config.get(:ex_gram, :token)]

    case Enum.find(sources, &(is_binary(&1) and String.trim(&1) != "")) do
      nil ->
        {:error,
         %ExGram.Error{
           code: :missing_token,
           message:
             "No bot token was found. Pass it with the token: option of the bot, like " <>
               "{MyBot, [method: :polling, token: \"...\"]}, or set it with " <>
               "config :ex_gram, token: \"...\". Only a non-blank string counts as a token."
         }}

      token ->
        {:ok, token}
    end
  end

  defp updates_worker(nil), do: raise("No updates method received, try with :polling or your custom module")

  defp updates_worker(name) when is_atom(name) do
    {updates_worker_module(name), %{}}
  end

  defp updates_worker({name, options}) when is_atom(name) do
    {updates_worker_module(name), Map.new(options)}
  end

  defp updates_worker_module(:webhook), do: ExGram.Updates.Webhook
  defp updates_worker_module(:noup), do: ExGram.Updates.Noup
  defp updates_worker_module(:polling), do: ExGram.Updates.Polling
  defp updates_worker_module(:test), do: ExGram.Updates.Test
  defp updates_worker_module(module) when is_atom(module), do: module
end
