set shell := ["sh", "-euc"]

[group('general')]
list:
    @just --list

[group('general')]
deps:
    mix deps.get

[group('general')]
compile: deps
    mix compile --warnings-as-errors

[group('test')]
test:
    mix test --warnings-as-errors

[group('lint')]
format *args="":
    mix format {{ args }}

[group('lint')]
credo:
    mix credo

[group('lint')]
dialyzer:
    mix dialyzer

[group('lint')]
deps-audit:
    mix deps.audit --ignore-file .mix_audit_ignore

[group('lint')]
hex-audit:
    mix hex.audit

[group('lint')]
[parallel]
audit: deps-audit hex-audit

# The workflow gates format, credo, dialyzer and both audits on matrix.run_linters, so
# only the newest toolchain runs them. Locally there is one toolchain, so this recipe
# runs every step: the strict equivalent of a full CI run, not a subset. The project is
# compiled by the dialyzer and test steps exactly as in the workflow; the only compile
# step of its own is the recompile without optional dependencies. Dialyzer is run
# without --format github, which changes how findings print, not what is checked.
#
# The workflow exports MIX_ENV=test, so this recipe does too: test/support is only on
# the compile path in that env, and dialyzer would skip it in dev.
#
# Every step the CI workflow runs, in its order, stopping at the first failure.
[group('lint')]
[env('MIX_ENV', 'test')]
ci: deps
    mix deps.compile
    mix format --check-formatted
    mix credo
    mix dialyzer
    mix test --warnings-as-errors
    mix compile --force --warnings-as-errors --no-optional-deps
    mix deps.audit --ignore-file .mix_audit_ignore
    mix hex.audit

# The same set as ci, under the name the docs and habit reach for.
[group('lint')]
lint: ci
