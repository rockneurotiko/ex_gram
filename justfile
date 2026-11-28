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

# Bumps the minor version in mix.exs, promotes the unreleased changelog section to a
# released heading, commits, tags and publishes. The project is pre-1.0, so the minor
# number is the release unit and the patch number restarts at zero.
#
# Refuses on a dirty working tree and when the changelog has nothing under
# `## Unreleased`, in both the real run and the dry run: a release plan taken from a
# tree full of unrelated edits is not the plan that would ship. The dry run reads the
# version, the changelog and the working tree, so it needs no network.
#
# Publishing is the last step and is not forced, so hex asks for confirmation before
# it uploads. A publish that fails leaves the release commit and tag in place; delete
# the tag before retrying.
#
# Release the unreleased work: bump, promote the changelog, commit, tag, publish.
[group('release')]
release *args="":
    #!/bin/sh
    set -eu

    case "{{ args }}" in
        "") ;;
        --dry-run) dry_run=1 ;;
        *) echo "usage: just release [--dry-run]" >&2; exit 2 ;;
    esac

    changelog=CHANGELOG.md

    if [ -n "$(git status --porcelain)" ]; then
        echo "refusing: the working tree is dirty" >&2
        exit 1
    fi

    version=$(sed -n 's/^  @version "\(.*\)"$/\1/p' mix.exs)
    next=$(echo "$version" | awk -F. '{ print $1 "." ($2 + 1) ".0" }')

    if [ -z "$(awk '/^## Unreleased$/ { inside = 1; next } inside && /^## / { exit } inside' "$changelog" | tr -d '[:space:]')" ]; then
        echo "refusing: $changelog has no entries under ## Unreleased" >&2
        exit 1
    fi

    echo "version:   $version -> $next (mix.exs)"
    echo "changelog: promote the unreleased entries to ## [$next] ($changelog)"
    echo "commit:    Release $next"
    echo "tag:       $next"
    echo "publish:   mix hex.publish"

    if [ -n "${dry_run:-}" ]; then
        echo "dry run: nothing was changed"
        exit 0
    fi

    sed "s/^  @version \"$version\"$/  @version \"$next\"/" mix.exs > mix.exs.tmp
    mv mix.exs.tmp mix.exs

    awk -v ver="$next" '
        /^## Unreleased$/ { print; print ""; print "## [" ver "]"; skip = 1; next }
        skip && /^$/ { skip = 0; next }
        { skip = 0; print }
    ' "$changelog" > "$changelog.tmp"
    mv "$changelog.tmp" "$changelog"

    git add mix.exs "$changelog"
    git commit -m "Release $next"
    git tag "$next"
    mix hex.publish
