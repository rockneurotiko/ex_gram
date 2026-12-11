# ExGram

ExGram is an Elixir client for the Telegram Bot API: the low level API module, the bot
framework on top of it, and the test adapter that intercepts requests in tests.

## Generated code

`lib/ex_gram.ex` holds the methods and models generated from the Bot API description. The
generated part is fenced by two markers:

    # START AUTO GENERATED
    # END AUTO GENERATED

Everything between them belongs to the generator (`extractor.py`), which rewrites the
region and formats the file. Do not edit inside the markers by hand, and do not
regenerate the file as part of an unrelated change: a fix to the generated surface is a
generator change, not a text edit. Everything outside the markers is hand written.

## Before reporting a result

CI runs `mix format --check-formatted`, the generation check (`python3 extractor.py --check`),
`mix credo`, `mix dialyzer`,
`mix test --warnings-as-errors`, a recompile without optional dependencies
(`mix compile --force --warnings-as-errors --no-optional-deps`) and two dependency audits
(`mix deps.audit --ignore-file .mix_audit_ignore`, `mix hex.audit`).

`just ci` is the single command that runs what CI enforces: dependency compile, format
check, generation check, credo, dialyzer, the tests, the recompile without optional dependencies and both
dependency audits, in CI order, stopping at the first failure with its exit code.
`just lint` is an alias for it. Never report a green run you did not make with it.

## Documentation

Module docs in `lib/` and the guides in `guides/*.md` are the sources. `mix docs` renders
them with ExDoc into `doc/`, which is gitignored: one HTML page per module, a markdown
counterpart beside it (`doc/ExGram.Adapter.md` next to `doc/ExGram.Adapter.html`), the
guides, and an epub build. Edit the sources, never the output.

To read the docs of a module, function or type of this project or of a dependency:

    mix run --eval 'IEx.Introspection.h({Module, :method, arity})'
    mix run --eval 'IEx.Introspection.t({Module, :type})'

## HTTP adapters

Every Bot API call goes through an adapter, resolved in this order:

1. the `adapter:` option of the call,
2. `config :ex_gram, adapter: MyAdapter`,
3. `ExGram.Adapter.Req` when Req is loaded,
4. `ExGram.Adapter.Tesla` when Tesla is loaded.

With no usable adapter a bot refuses to start and returns an `ExGram.Error` naming the
missing dependencies, instead of failing on the first request.

## Real-world checks

`ExGram.Test` and the unit tests are the default. When a task needs proof of what Telegram
really does (a method's accepted parameters, update shapes, button flows, edits, media, groups,
channels, inline mode, stickers) or a comparison of this branch with `master`, use the lab under
`lab/` and follow the `ex-gram-lab` skill in `.agents/skills/ex-gram-lab/SKILL.md`.

- Run `lab/bin/doctor` first. It checks the bots, the Telethon login and the optional group and
  channel, and says which fixes need a human.
- The lab needs a root `.env` (gitignored) and a Telethon session in `lab/tglab/.state`
  (gitignored). Setup is in `lab/SETUP.md`. Never read, print or commit either, and never ask
  for a token, code or password in chat.
- Keep it to the dedicated test bots and chats, with low volume. It is not part of `just ci`
  and never runs in CI.
- Report what was run, the evidence paths under `lab/runs/` and what was not validated.

## Writing

Write no em dashes in this repository: not in code, comments, docs, guides, test names or
commit messages. Rewrite the sentence, or use a comma, a colon or a hyphen.
