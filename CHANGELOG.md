# Changelog

## Unreleased
- Upload the files of `InputSticker` parameters: `createNewStickerSet`, `addStickerToSet` and `replaceStickerInSet`
  now accept `{:file, path}` and `{:file_content, content, filename}` in the `sticker` field, as the model documents, instead of failing to encode the tuple.

- Every generated method spec labels the trailing keyword argument `opts`, in the safe variant as well
  as the bang variant. Before, the safe variant called it `options` and the bang variant `ops`, so
  `send_poll/4` documented both its answer options and the keyword list as `options`. A mandatory
  parameter keeps the name the Bot API gives it.
- The Req and Tesla adapters classify a response through the single
  `ExGram.Adapter.response/1` instead of a copy each. A body the Req adapter cannot decode is
  `:invalid_response_body` instead of a transport failure, a Req transport failure now reads
  `transport error: ...` instead of `Request failed with exception: ...`, and a Tesla return in
  neither `{:ok, _}` nor `{:error, _}` shape is `:invalid_adapter_response` instead of a
  `FunctionClauseError`.
- The Tesla adapter reports an undecodable or empty response body as `:invalid_response_body`,
  matching the Req adapter, instead of passing the raw body on for classification.
- Errors name the parameter instead of its position when a mandatory argument has the wrong type, and
  every API error records the method that produced it in `metadata.method`, so a failure can be
  attributed without instrumenting the call.
- Missing-token and parameter errors now carry the bot in `metadata` alongside the called method, and
  a blank token is rejected instead of producing a tokenless request.
- `ExGram.Error` gains `retry_after`, taken from the Bot API response parameters (including
  string-keyed `parameters`), and `ExGram.Error.from_api_response/1` is the single constructor for
  API errors, accepting string-keyed bodies and returning `:invalid_api_response` instead of raising.
  `code`, `message` and `metadata` keep their current values.
- The default `handle_error/1` logs at error level and returns the error, so a handler whose send fails
  is no longer silent. The not-handled sentinel is not logged.
- Bots can override `start_link/1` and `child_spec/1`, and the default `handle_error/1` log line is
  now bounded.
- Calling `ExGram.Dsl.edit/3`, `edit/4` or `edit/5` with an unknown edit kind raises
  `%ExGram.Error{code: :invalid_dsl_args}` naming the argument, instead of a bare string or a
  `FunctionClauseError`, so a caller can rescue the library's own error type.
  `extract_inline_id_params/1` raises the same error when the target carries no
  message or inline id.
- `ExGram.Dsl.extract_response_id/1` returns `:error` for a shape that carries no id instead of
  raising `FunctionClauseError`.
- Polling waits `retry_after` when the Bot API rate limits a request, clamped between the polling
  interval and one hour by default (`max_retry_delay:`, 3,600,000 ms, configurable per bot along
  with `polling_timeout:` and `error_polling_timeout:`), falls back to a five second
  wait when the hint is missing or the request fails another way, logs each failed fetch by its
  error message alone, and stops the updates worker with
  `{:shutdown, {:authentication_failed, code}}` on a rejected token instead of retrying forever.
  A `max_retry_delay` below `polling_timeout` raises at startup.
- `ExGram.Adapter.resolve/1` picks the adapter in one place: the call's `adapter:` option, then
  `config :ex_gram, adapter:`, then `ExGram.Adapter.Req` when Req is loaded, then `ExGram.Adapter.Tesla`.
  A bot refuses to start with `%ExGram.Error{code: :no_adapter}` when none of them can be used, and that
  error now says why each built-in adapter is unavailable. An adapter that is not a loaded module
  exporting `request/4` is rejected with `:invalid_adapter` instead of failing with an undefined
  function on the first send, and `adapter: false` is rejected as `:invalid_adapter` instead of being
  ignored.
- A bot resolves its token from the `token:` option and then from `config :ex_gram, token:`. `nil`, an
  empty or whitespace-only string and any value that is not a string count as absent, and
  startup returns `%ExGram.Error{code: :missing_token}` naming both sources, instead of
  registering a bot that never receives anything.
- The demo modules under `lib/examples/` are no longer compiled or shipped.
- A handler that returns anything other than the context now logs a warning naming the handler and the
  shape of the returned value, without echoing the value itself, instead of discarding its queued answers
  silently. The not-handled sentinel is still not warned about, and the dispatcher's return value is
  unchanged.
- `ExGram.Middleware.halt/1` and the `halted` field stop the handler on every entry point: updates,
  casts, infos, `ExGram.Bot.message/2` and any other direct call to a bot's dispatcher. Before, only the
  update path checked `middleware_halted`, so the same middleware stopped a handler for an update and let
  it run for the others. A halted request sends none of the queued answers, including the ones queued
  before the halt, which the cast, info and message paths used to send once the handler returned, and
  any a handler itself queued before halting. On
  `ExGram.Bot.message/2` and on a direct call to the dispatcher a middleware halt returns
  `:halted` instead of the handler's list of sent answers, and in `:sync` mode a handler
  that halts before sending anything does too, while an update (`{:update, _}`) keeps
  replying `:ok`.
- Fixed the middleware examples and docs: examples that queued an answer and halted without sending it
  now send it, the tuple form of `middleware/2` declarations is corrected, and the docs state that
  `halted` and `middleware_halted` both stop the chain and the handler and that queued answers need
  `send_answers/1` first.
- Lab: owner checks fail closed without `LAB_OWNER_ID`, evidence failures exit non-zero, `lab bot` no
  longer deletes the webhook, and ambiguous ack failures no longer drop a held reply.
- CI: the generation check runs on the Python standard library only and installs nothing, and
  stale Travis and docs artifacts are removed.

## [0.72.0]
- Update the Bot API models. The new method `setMySettings` changes the bot settings that used to be
  exclusive to @BotFather (inline mode and its placeholder, location requests, privacy mode, managed bots,
  topics in private chats, guest and join request queries, `callback_query_mode`...). `WriteAccessAllowed`
  takes `inviter`, and the descriptions of `CallbackQuery`, `InlineQuery`, `ChosenInlineResult`,
  `KeyboardButton` and `Message` cover the settings of the new method.
- Breaking changes from the API:
  - `getMe` now returns the new `ExGram.Model.BotFullInfo` model instead of `ExGram.Model.User`. The
    bot-specific fields that used to live on `User` (`can_join_groups`, `can_read_all_group_messages`,
    `supports_guest_queries`, `supports_inline_queries`, `can_connect_to_business`, `has_main_web_app`,
    `has_topics_enabled`, `allows_users_to_create_topics`, `can_manage_bots` and
    `supports_join_request_queries`) are only on `BotFullInfo` now, which also adds `active_usernames`,
    `inline_query_placeholder`, `needs_inline_query_location` and `has_topic_sidebar`. Reading those fields
    from a `User`, or matching `%ExGram.Model.User{}` against the result of `ExGram.get_me/1`, needs
    `ExGram.Model.BotFullInfo`. `cnt.bot_info` is now a `BotFullInfo` too.
  - `ExGram.Model.RichBlockExpandableBlockQuotation` and
    `ExGram.Model.InputRichBlockExpandableBlockQuotation` take `blocks` (a list of nested blocks) instead
    of `text`, so both the quotes you build and any pattern match reading `text` from them need updating.
  - `StoryAreaPosition` is now `AreaPosition`, because it describes the position on a TON wallet card as
    well as on a story: pattern matches on `ExGram.Model.StoryAreaPosition` need to use
    `ExGram.Model.AreaPosition`. Story areas are unchanged apart from that field type.
- Update the Bot API models. New methods: `sendWidget`, `sendSharedWidget`, `editMessageWidgetData`,
  `editSharedWidgetData`, `answerWidgetQuery`, `getChatShareThemeBackdrops`, `getUniqueGift` and
  `deleteBusinessAccountGift`, together with the widget, TON and chat share theme models they use.
  `verifyChat` and `verifyUser` also take `custom_description_parse_mode` and `custom_description_entities`.
- Telegram no longer requires `chat_id` on the send methods that accept `ephemeral_message_parameters`
  (`sendMessage`, `sendPhoto`, `sendAudio`, `sendDocument`, `sendVideo`, `sendAnimation`, `sendVoice`,
  `sendVideoNote`, `sendLocation`, `sendVenue`, `sendContact`, `sendSticker`, `sendLivePhoto` and
  `sendRichMessage`), so it can be left out on an ephemeral reply. ExGram keeps it as the first positional
  argument there, so existing calls keep working, and it accepts `nil`, which leaves `chat_id` out of the
  request body:
  `ExGram.send_message(nil, "Hi", ephemeral_message_parameters: %ExGram.Model.EphemeralMessageParameters{receiver_user_id: user_id})`.
  The methods that already took it as an option (`editMessageText`, `editMessageCaption`,
  `setChatMenuButton`, `sendGift`...) are unchanged, and every other method still requires it.
- Reduce the memory Dialyzer needs to build a PLT that includes ExGram (about 3.7 GB down to
  1.4 GB when building the PLT with ExGram and a few dependencies, and the build takes half the
  time). The union models (`RichText`, `RichBlock`, `MessageOrigin`...) now write the subtypes
  with the same fields as one map type, `%{__struct__: A | B, ...}`, instead of one remote
  type each. The set of accepted values is the same.
- Update the dependencies with published security advisories: `hackney` 4.9.1 (the requirement
  was `~> 4.0.2`, which kept it on 4.0.3 with five advisories; it is now `~> 4.0`), `cowlib`
  2.21.0, `gun` 2.7.0, `plug_crypto` 2.2.1 and `ssl_verify_fun` 1.1.9. `mix deps.audit` was
  failing in CI because of them.
- Update `plug` to 1.20.4, which charges part and header framing against the multipart
  `:length` limit, and `hackney` to 4.12.2, which brings `idna` 8.0.0 and no longer decodes
  punycode labels before checking their length. `hackney` 4.12 depends on `quic` 3, which needs
  OTP 27 or later, so OTP 26 is no longer supported and no longer tested in CI.

## [0.71.0]
- Upload files placed inside an `InputRichMessage` (`sendRichMessage`, `sendRichMessageDraft`,
  `editMessageText`, `editEphemeralMessageText`). `{:file, path}` and
  `{:file_content, content, filename}` in the `media` list, in media blocks and in blocks nested
  into collages, slideshows, details and other containers are sent as multipart parts and
  referenced with `attach://`. Before, they were JSON-encoded as-is and the request failed.
- Update dependencies with security advisories

## [0.70.1]
- Resolve the rich message subtypes added in Bot API 10.3. The `buttons`, `document` and
  `expandable_blockquote` blocks (`RichBlock` and `InputRichBlock`) and the `button` rich text
  (`RichText`) had no `ExGram.Model.Subtype` clause, so casting any response containing one
  failed with a `FunctionClauseError`. This affected every rich message with a button, however
  it was built, since Telegram echoes the parsed blocks back in the response.

## [0.70.0]
- Update Bot API to 10.3
- Bot API 10.3 replaced the `receiver_user_id` and `callback_query_id` options with the
  `ephemeral_message_parameters` struct on `sendMessage`, `sendAnimation`, `sendAudio`,
  `sendDocument`, `sendLivePhoto`, `sendPhoto`, `sendSticker`, `sendVideo`, `sendVideoNote`,
  `sendVoice`, `sendContact`, `sendLocation` and `sendVenue`. This is handled in a
  backward-compatible way: calls still using `receiver_user_id:`/`callback_query_id:` are
  automatically translated into `ephemeral_message_parameters`; calls already using
  `ephemeral_message_parameters` are unaffected.
- Add backward-compatible `edit_ephemeral_message_text/5` wrapper (`text` is now optional in the API)

## [0.69.0]
- Update Bot API to 10.2

## [0.68.0]
- Update dependencies and relax their version requirements

## [0.67.0]
- Update Bot API to 10.1
- Add `RichText` and `RichBlock` subtype implementations
- Add `InputMediaLink` subtype to `InputPollOptionMedia`
- Add `InputRichMessageContent` subtype to `InputMessageContent`
- Add backward-compatible `edit_message_text/2` wrapper (`text` is now optional in the API)
- New methods: `answerChatJoinRequestQuery`, `sendChatJoinRequestWebApp`, `sendRichMessage`, `sendRichMessageDraft`
- Update credo and ex_doc
- Support for Elixir 1.20 and Erlang 29

## [0.66.0]
- Fix #213, adapter errors with message as string always
- Update Bot API to 10.0

## [0.65.0]
- Update Bot API to 9.6

## [0.64.0]
- Add Bot init hooks, allow to hook on bot's init to execute custom methods.
- Add `get_me: boolean()` option to `use ExGram.Bot` to enable/disable initial get_me. It's enabled by default.
- Breaking: Now to disable initial get_me call, instead of using a hardcoded username it's `get_me: false` 

## [0.63.0]
- Spawn on handler attaching opentelemetry context if provided
- Add opentelemetry guide

## [0.62.0]
- Add :telemetry integration
- Improve testing capabilities using :telemetry to automatically call ExGram.Test.allow on the bot's dispatcher and updates

## [0.61.0]
- Keyboards detect row of rows and unwraps them, allowing for dynamic building of rows
- Custom inspect for keyboard
- Support for custom webhook paths in production deployments (default: "/telegram")
- Improved Cast.cast with type checking in more types

## [0.60.0]
- Clean README.md and separate content in different guides in [./guides](./guides)
- Added `:scopes` and `:lang` options to the `command` macro ( #202 by @txssu )
- Added ExGram.Dsl.MessageEntityBuilder to build messages with MessageEntity instead of markdown or html
- If `MDEx` is installed as a dependency, a module `ExGram.Markdown` will be provided to transform from markdown to MessageEntities. 
- Improved ExGram.Dsl.Keyboard macros and helpers
- Improved `ExGram.Adapter.Test` to enable actually real and useful tests 
- Added `on_result` DSL to "interject" the result of the previous enqueued action
- Simplified the Macros.Helper, now it's easier to deal with params AST
- Added parameters description to models and methods @doc field
- Fix Tesla and Req adapters to return proper Telegram errors
- Added the possibility to pass `chat_id` and `message_id` directly to delete and edit DSL helpers
- Fix ignore username middleware not working when the message has a newline after the command `"/command\nhey"` (#200)
- `extract_info` looks at phono's `caption` to check for commands/regex (#201)

## [0.58.0]
- Update to version 9.5
- Added support to multiple return types on casting (fixes #196)
- Implemented Subtype protocol to 10 generic types missing.
- Added credo check to make sure new generic types don't miss the protocol implementation
- Added support to media input files (fixes #195)
- Add timeouts to Req adapter to handle longpolling correctly
- Add missing types and updates on `extract_user`, `extract_chat` and `extract_update_type`

## [0.57.0]
- Update to Elixir 1.19 and Erlang 28.1.1
- Update ex_doc dependency
- Added CI
- Added Req adapter

## [0.56.1}
- Fix paid reaction type: https://github.com/rockneurotiko/ex_gram/pull/192 by @prtngn

## [0.56.0]
- Update to version 9.1: https://core.telegram.org/bots/api-changelog#july-3-2025
- Fix: `init/1` callback is called on Dispatcher init instead of Supervisor init, allowing to the user to have the Dispatcher pid
- Change: `middleware_halted` now stop the request.

## [0.55.1]
- Fix: Only reload JSON engine of configuration is set

## [0.55.0]
- Update Telegram API to 9.0: https://core.telegram.org/bots/api#april-11-2025
- Update Telegram API to 8.3: https://core.telegram.org/bots/api#february-12-2025

## [0.54.0]
- Add ExGram.Cast to convert responses to models
- Fix webhook response casting, now all should be models
- Fix webhook options allowed_updates when sending a multipart

## [0.53.0]
- Update Telegram API to 7.5: https://core.telegram.org/bots/api#june-18-2024

- Breaking changes from the API:
  - `ExGram.get_chat` now returns the new `ExGram.Model.ChatFullInfo` instead of `ExGram.Model.Chat`
  - `ExGram.send_invoice`, `ExGram.create_invoice_link` and  now have 1 less mandatory param, `provider_token` now is optional. If `nil` it will use telegram stars
  - `ExGram.Model.Chat` now have less fields, to get the full chat you need to use `ExGram.get_chat`

## [0.52.2]
- Update Telegram API to 7.2: https://core.telegram.org/bots/api#march-31-2024

## [0.52.1]
- Fix ChatBoostSource, MaybeInaccessibleMessage, MessageOrigin and ReactionType subtypes for decoding

## [0.52.0]
- DSL public method changes:
  - Deprecated `extract_group`, now it's called `extract_chat`
  - `extract_update_type` now returns `{:ok, type} | :error` instead of `type | :error`
  - `extract_message_type` now returns `{:ok, type} | :error` instead of `type | :error`

- Fix decoding inner structs on messages
- Remove maxwell
- Remove inch_ex
- Webhook url supports protocol and port
- Add and apply styler

## [0.51.1]
- Fix #131. Now multi bots with the same module is possible.

## [0.51.0]
- Added options on polling and webhook methods.
WARNING: If you use custom module for method updates, the initial parameters passed to the `start_link/1` has changed. Before: `{:bot, pid, :token, token}` Now: `%{bot: pid, token: token}` + options configured on children setup

## [0.50.2]
- Update Telegram API to 7.1: https://core.telegram.org/bots/api#february-16-2024

## [0.50.1]
- Fix timeout on different Tesla adapters

## [0.50.0]
- Update Telegram API to 7.0: https://core.telegram.org/bots/api#december-29-2023

## [0.41.0]
- Update Telegram API to 6.8: https://core.telegram.org/bots/api#august-18-2023
- Fix return types for arrays

## [0.40.0]
- getMyCommands and deleteWebhook has parameters
- Update Telegram API to 6.7: https://core.telegram.org/bots/api#april-21-2023
- Models fields now can have union types
- Add Webhook updates adapter
- Remove InputFile, it wasn't a real model


## [0.34.0]
- Update Telegram API to 6.6: https://core.telegram.org/bots/api#march-9-2023
- Breaking changes from the API:

`thumb` fields renamed to `thumbnail` on models and methods.

## [0.33.0]
- Update Telegram API to 6.5: https://core.telegram.org/bots/api#february-3-2023
- import Config instead of use Mix.Config

## [0.32.0]
- Add test_environment config and build path accordingly

## [0.31.0]
- Update Telegram API to 6.4: https://core.telegram.org/bots/api#december-30-2022

## [0.30.0]
- Update Telegram API to 6.3: https://core.telegram.org/bots/api#november-5-2022

## [0.29.0]
- Add SendDocument response and answer_document DSL

## [0.28.0]
- [Major] Update Telegram API to 6.2: https://core.telegram.org/bots/api#august-12-2022

## [0.27.0]
- [Major] Update Telegram API to 6.0: https://core.telegram.org/bots/api#april-16-2022

## [0.26.0]
- Update Telegram API to 5.6

## [0.25.0]
- Update Telegram API to 5.4

## [0.24.1]
- Add original API descriptions to methods and models

## [0.24.0]
- Update Telegram API to 5.3
- Breaking changes from the API:

Renamed method kickChatMember to banChatMember

Renamed method getChatMembersCount to getChatMemberCount

ChatMember now has specific subtypes (ChatMemberOwner, ChatMemberAdministrator, ChatMemberMember, ChatMemberRestricted, ChatMemberLeft, ChatMemberBanned)

BotCommandScope now has specific subtypes (BotCommandScopeDefault, BotCommandScopeAllPrivateChats, BotCommandScopeAllGroupChats, BotCommandScopeAllChatAdministrators, BotCommandScopeChat, BotCommandScopeChatAdministrators, BotCommandScopeChatMember)

## [0.23.0]
- Update Telegram API to 5.2

## [0.22.0]
- Update Telegram API to 5.1
- Add credo and fix all the issues

## [0.21.0]
- Add `{:file_content, "CONTENT", "filename.ext"}` format on `file` fields to send content directly instead of using a file path

## [0.20.0]
- Big refactor fixing bugs on the process

## [0.15.0]
- Update Telegram API to 5.0
- extractor.py now copy to clipboard the autogenerated text

## [0.14.0]
- Update Telegram API to 4.8

## [0.13.0]
- Use Supervisor.init instead of supervisor/1
- Add "description" option to `command` macro
- Add `setup_commands` option to `use ExGram.Bot` to send the commands at startup

## [0.12.0]
- Use new generator using a generic JSON

## [0.11.0]
- Update Telegram API to 4.7

## [0.10.0]
- Update Telegram API to 4.6

## [0.9.0]
- Warn when fetching token by bot's name and there are no token
- Update Telegram API to 4.5

## [0.8.1]
- Add the ability to configure custom tesla middlewares
- Fix regex macros, couldn't compile

## [0.8.0]
- Add Tesla adapter for HTTP and setting it as default
- Add ability to select Tesla adapter (tested with hackney and gun)
- Added documentation
- Added template for creating a bot

## [0.7.1]
- Fix an error when not receiving updates the local update_id keeps increasing and makes an infinite loop of retrieving updates

## [0.7.0]
- Update to BOT API 4.4
- Set a softer version in README

## [0.6.2]
- Update to BOT API 4.3

## [0.6.1]
- Update to BOT API 4.2
- Add default handle_info handler and change timeout
- Remove Supervisor.Spec uses, clean start_link and child_spec code

## [0.6.0]

- Handle when update_worker is nil and raise a better message
- Add `{:edited_message, msg}` message
- Relax hackney version
- Allow to specify JSON engine to use `config :ex_gram, json_encoder: Jason`
- Http implementation details moved from `ExGram` to `ExGram.Adapter.Http`
