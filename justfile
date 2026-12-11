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

# The workflow gates format, credo, dialyzer, the generation check and both audits on
# matrix.run_linters, so only the newest toolchain runs them. Locally there is one toolchain,
# so this recipe runs every step: the strict equivalent of a full CI run, not a subset. The
# project is compiled by the dialyzer and test steps exactly as in the workflow; the only
# compile step of its own is the recompile without optional dependencies. Dialyzer is run
# without --format github, which changes how findings print, not what is checked.
#
# The generation check needs Python (standard library only) and a mix that can format, so it runs after
# the dependencies are compiled. It fetches the pinned spec and fails when the spec is
# unreachable, not only when the generated code has drifted. It runs after the format check,
# because it compares whole files: a whitespace slip in hand-written code would otherwise be
# reported as a spec difference.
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
    python3 extractor.py --check
    mix credo
    mix dialyzer
    mix test --warnings-as-errors
    mix compile --force --warnings-as-errors --no-optional-deps
    mix deps.audit --ignore-file .mix_audit_ignore
    mix hex.audit

# The same set as ci, under the name the docs and habit reach for.
[group('lint')]
lint: ci

# Bumps the version in mix.exs, promotes the unreleased changelog section to a released
# heading, commits, tags and publishes. Pre-1.0 the minor number is the release unit, so
# a release takes it and the patch number restarts at zero; a version carrying a
# prerelease suffix releases as the version it previews, so 0.72.0-rc.1 becomes 0.72.0
# instead of skipping to 0.73.0. A patch under an existing minor stays a hand edit.
#
# Refuses on a dirty working tree, when the changelog has nothing under `## Unreleased`,
# when mix.exs has no readable @version and when the release tag already exists, in both
# the real run and the dry run. The tag check runs before anything is written, so a tag
# left over from an earlier attempt cannot strand a release commit. The dry run reads
# the version, the changelog, the tags and the working tree, so it needs no network.
#
# Publishing is the last step and is not forced, so hex asks for confirmation before it
# uploads; nothing is pushed, so the tarball links to a tag that only resolves once the
# release commit and tag are pushed. A publish that fails leaves them in place: rerun
# `mix hex.publish`, not this recipe, which would plan the next version.
#
# Release the unreleased work: bump, promote the changelog, commit, tag, publish.
[group('release')]
release *args="":
    #!/bin/sh
    set -eu

    {{ if args == "" { "dry_run=" } else if args == "--dry-run" { "dry_run=1" } else { error("usage: just release [--dry-run]") } }}

    changelog=CHANGELOG.md

    if [ -n "$(git status --porcelain)" ]; then
        echo "refusing: the working tree is dirty" >&2
        exit 1
    fi

    version=$(sed -n 's/^  @version "\(.*\)"$/\1/p' mix.exs)

    if [ -z "$version" ]; then
        echo "refusing: mix.exs has no @version line to bump" >&2
        exit 1
    fi

    case "$version" in
        *-*) next=${version%%-*} ;;
        *) next=$(echo "$version" | awk -F. '{ print $1 "." ($2 + 1) ".0" }') ;;
    esac

    if [ -z "$(awk '/^## Unreleased$/ { inside = 1; next } inside && /^## / { exit } inside' "$changelog" | tr -d '[:space:]')" ]; then
        echo "refusing: $changelog has no entries under ## Unreleased" >&2
        exit 1
    fi

    if git rev-parse --quiet --verify "refs/tags/$next" > /dev/null 2>&1; then
        echo "refusing: tag $next already exists" >&2
        exit 1
    fi

    echo "version:   $version -> $next (mix.exs)"
    echo "changelog: promote the unreleased entries to ## [$next] ($changelog)"
    echo "commit:    Release $next"
    echo "tag:       $next"
    echo "publish:   mix hex.publish (asks for confirmation)"
    echo "push:      none, the commit and tag stay local until you push them"

    if [ -n "$dry_run" ]; then
        echo "dry run: nothing was changed"
        exit 0
    fi

    trap 'rm -f mix.exs.tmp "$changelog.tmp"' EXIT

    sed "s/^  @version \"$version\"$/  @version \"$next\"/" mix.exs > mix.exs.tmp
    mv mix.exs.tmp mix.exs

    awk -v ver="$next" '
        /^## Unreleased$/ { print; print ""; print "## [" ver "]"; skip = 1; next }
        skip && /^$/ { skip = 0; next }
        { skip = 0; print }
    ' "$changelog" > "$changelog.tmp"
    mv "$changelog.tmp" "$changelog"

    git add mix.exs "$changelog"

    if ! git commit -m "Release $next"; then
        git reset -q --hard HEAD
        echo "restored mix.exs and $changelog: the release commit failed" >&2
        exit 1
    fi

    git tag "$next"
    mix hex.publish
