#!/usr/bin/env python3

import argparse
import difflib
import json
import os
import shlex
import shutil
import tempfile
import urllib.error
import urllib.request


DEBUG = False

# Telegram made chat_id optional on the methods that can send an ephemeral reply, so it can be
# left out there. ExGram keeps it as the first positional argument and allows nil, which leaves
# it out of the request body. These are the methods that take it as a keyword option instead:
# the ones that accept an inline_message_id, plus the chat menu button and sendGift.
CHAT_ID_OPTION_METHODS = {
    "editMessageCaption",
    "editMessageLiveLocation",
    "editMessageMedia",
    "editMessageReplyMarkup",
    "editMessageText",
    "editMessageWidgetData",
    "getChatMenuButton",
    "getGameHighScores",
    "sendGift",
    "setChatMenuButton",
    "setGameScore",
    "stopMessageLiveLocation",
}
# The input is a commit or tag of the spec repository. The header records the commit it
# resolves to, so a regeneration can be attributed to a spec change or to a change here.
API_REPO = "rockneurotiko/telegram_api_json"
API_FILE = "exports/tg_api.json"
# The one pin: --check regenerates from this commit, and CI runs --check, so bumping the spec and
# regenerating lib/ex_gram.ex cannot come apart. A commit rather than a tag, because a tag can move.
SPEC_VERSION = "aa9f604f14e6c82845d1cf416c2784c438e22f95"
START_MARKER = "# START AUTO GENERATED"
END_MARKER = "# END AUTO GENERATED"


def debug(t):
    if DEBUG:
        print("\n# " + t)


def maybe_atom(name, is_return):
    return ":{}".format(name) if not is_return else name


def parse_type_name(name, is_return):
    if name == "int":
        return ":integer" # maybe_atom("integer", is_return)
    if name == "str":
        return ":string" # return "String" if is_return else ":string"
    if name == "bool":
        return ":boolean" # maybe_atom("boolean", is_return)
    if name == "float":
        return ":float"  # maybe_atom("float", is_return)
    if name == "file":
        return ":file"  # maybe_atom("file", is_return)
    if name == "True" or name == "true":
        return "true"
    if name == "String":
        return "String"
    if name[0].isupper():
        return "ExGram.Model.{}".format(name) if is_return else name

    if name[0] == "array":
        ts = [parse_type_name(x, is_return) for x in name[1]]
        t = ts[0] if len(ts) == 1 else "[{}]".format(", ".join(ts))
        return "{{:array, {}}}".format(t)

    return ":any"


def generate_type(typ, is_return):
    if len(typ) == 0:
        return [":any"]

    if len(typ) == 1:
        return [parse_type_name(typ[0], is_return)]

    if typ[0] == "array":
        array_type = parse_type_name(typ[1][0], is_return)
        return ["[{}]".format(array_type)]

    return [parse_type_name(x, is_return) for x in typ]


def generate_param(param, model, nullable=()):
    param_s = "{{{}, {}, \"{}\"{}}}"

    name = ":{}".format(param['name']) if model else param['name']
    debug("Extracting type: " + name)
    ts = generate_type(param['type'], False)
    if param['name'] in nullable:
        ts.append("nil")
    t = "[{}]".format(', '.join(ts))
    description = clean_description(param['description'] or "")
    optional = param['optional'] and param['name'] not in nullable
    extra = ", :optional" if optional else ""

    return param_s.format(name, t, description, extra)


def clean_description(description):
    return description.replace("\n", " ").replace('"', '\\"').replace("“", '\\"')

def clean_returned_type(returned):
    if len(returned) == 0:
        return ":any"
    elif len(returned) == 1:
        return returned[0]
    else:
        return "[{}]".format(", ".join(returned))

def generate_model(model):
    model_s = "model({}, [{}], \"{}\")"
    name = model['name']
    description = model['description']
    debug("Generating model: " + name)
    params = [generate_param(param, True) for param in model['params']]

    return model_s.format(name, ", ".join(params), clean_description(description))


def generate_method(method):
    method_s = """method({}, "{}", [{}], {}, "{}")"""
    name = method['name']
    description = method['description']
    debug("Generating method: " + name)
    typ = ":get" if method['type'] == 'get' else ':post'

    params = method['params']
    # chat_id stays positional on these methods, and nil leaves it out of the request body for
    # an ephemeral reply (see CHAT_ID_OPTION_METHODS). Only the methods where the API itself no
    # longer requires it accept nil.
    chat_id_optional = any(p['name'] == 'chat_id' and p['optional'] for p in params)
    nullable_chat_id = ("chat_id",) if chat_id_optional and name not in CHAT_ID_OPTION_METHODS else ()
    args = [generate_param(param, False, nullable_chat_id) for param in params]
    returned = generate_type(method['return'], True)

    return method_s.format(typ, name, ", ".join(args), clean_returned_type(returned), clean_description(description))


def generate_primitive_type_spec(ptype):
    """Convert a primitive_type from the API JSON to an Elixir type spec."""
    if ptype == "str":
        return "String.t()"
    if ptype == "int":
        return "integer()"
    if ptype == "bool":
        return "boolean()"
    if ptype == "float":
        return "float()"
    if isinstance(ptype, list) and ptype[0] == "array":
        inner = ptype[1][0] if len(ptype[1]) == 1 else ptype[1]
        return "[{}]".format(generate_primitive_type_spec(inner))
    # It's a model reference
    if isinstance(ptype, str) and ptype[0].isupper():
        return "{}.t()".format(ptype)
    return "any()"


def generate_primitive_type_elixir(ptype):
    """Convert a primitive_type from the API JSON to an Elixir value for primitive_types/0."""
    if ptype == "str":
        return ":string"
    if ptype == "int":
        return ":integer"
    if ptype == "bool":
        return ":boolean"
    if ptype == "float":
        return ":float"
    if isinstance(ptype, list) and ptype[0] == "array":
        inner_types = ptype[1]
        inner = inner_types[0] if len(inner_types) == 1 else inner_types
        return "{{:array, {}}}".format(generate_primitive_type_elixir(inner))
    # It's a model reference (e.g. "RichText")
    if isinstance(ptype, str) and ptype[0].isupper():
        return ptype
    return ":any"


def generate_generic(model):
    name = model['name']
    types_s = ", ".join(model['subtypes'])

    primitive_types = model.get('primitive_types', [])

    # Types that are not models, they are added to the union by union_type/2, which also
    # groups the subtypes with the same fields to keep the specs small for Dialyzer.
    primitive_specs = [generate_primitive_type_spec(pt) for pt in primitive_types]
    types_t = "union_type([{}], [{}])".format(", ".join(primitive_specs), types_s)

    # Build primitive_types/0 function if needed
    if primitive_types:
        primitive_values = ", ".join([generate_primitive_type_elixir(pt) for pt in primitive_types])
        primitive_fn = """\n  def primitive_types do
    [{}]
  end""".format(primitive_values)
    else:
        primitive_fn = ""

    return """defmodule {} do
  @moduledoc \"\"\"
  {} model. Valid subtypes: {}
  \"\"\"
  {}

  defstruct []

  def decode_as, do: %{}

  def subtypes do
    [{}]
  end{}
  end""".format(name, name, types_s, types_t, "{}", types_s, primitive_fn)


def fetch_json(url, headers=None):
    """Nothing is generated from a fetch that did not answer, so an unreachable, rejected or
    non-JSON input is an error here rather than an empty or stale definition further down."""
    try:
        request = urllib.request.Request(url, headers=headers or {})
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        raise SystemExit("could not fetch {}: HTTP {}: {}".format(url, error.code, error.reason or error))
    except (OSError, ValueError) as error:
        raise SystemExit("could not fetch {}: {}".format(url, error))


def get_definition(version):
    return fetch_json("https://raw.githubusercontent.com/{}/{}/{}".format(API_REPO, version, API_FILE))


def commit_and_date(version):
    """The commit the version resolves to and its date, so the header names the immutable commit
    that was used and the same version always renders the same text."""
    url = "https://api.github.com/repos/{}/commits/{}".format(API_REPO, version)
    token = os.environ.get("GITHUB_TOKEN")
    headers = {"Authorization": "Bearer {}".format(token)} if token else None
    commit = fetch_json(url, headers=headers)
    try:
        sha = commit["sha"]
        date = commit["commit"]["committer"]["date"][:10]
    except (KeyError, TypeError, IndexError) as error:
        raise SystemExit("unexpected response from {}: missing commit sha or committer date ({})".format(url, error))
    if not isinstance(sha, str) or not isinstance(date, str):
        raise SystemExit("unexpected response from {}: missing commit sha or committer date".format(url))
    return sha, date


def maybe_replace(text, path="lib/ex_gram.ex"):
    with open(path, "r") as f:
        current = f.read()

    if START_MARKER not in current or END_MARKER not in current:
        raise SystemExit("{} has no generated region markers, refusing to overwrite it".format(path))

    start = current[:current.find(START_MARKER)].strip()
    end = current[current.find(END_MARKER) + len(END_MARKER):]

    with open(path, "w") as f:
        f.write(start + text + end)

    if os.system("mix format {}".format(shlex.quote(path))) != 0:
        with open(path, "w") as f:
            f.write(current)
        raise SystemExit("mix format failed, {} is left as it was".format(path))


def parse_args():
    parser = argparse.ArgumentParser(description="Generate the ExGram methods and models from the Telegram Bot API spec.")
    parser.add_argument(
        "--spec-version",
        help="Commit or tag of {} to generate from, for example {}. Required to generate, optional with "
        "--check, which falls back to the pinned {}.".format(API_REPO, "0.9.6", SPEC_VERSION),
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Regenerate into a temporary directory and exit 1 if lib/ex_gram.ex differs, writing nothing.",
    )
    parser.add_argument("--dry-run", action="store_true", help="Print the result without writing lib/ex_gram.ex.")
    args = parser.parse_args()

    if args.spec_version is None and not args.check:
        parser.error("--spec-version is required unless --check is given, which uses the pinned {}".format(SPEC_VERSION))

    return args


def generate(version):
    """The generated region, header included, for a spec version."""
    # The commit is resolved first and the definition is fetched by that sha: a tag that moves
    # between the two fetches would otherwise leave a header naming one commit and a body
    # built from another.
    commit, date = commit_and_date(version)
    definition = get_definition(commit)
    # A tag or an abbreviated commit is named next to the full commit it resolved to.
    pin = commit if commit.startswith(version) else "{} ({})".format(version, commit)
    header = "# Generated from {}@{} on {}.".format(API_REPO, pin, date)

    models = [generate_model(model) for model in definition['models']]
    methods = [generate_method(method) for method in definition['methods']]
    generics = [generate_generic(generic) for generic in definition['generics']]

    methods_str = "\n\n".join(methods)
    models_str = "\n\n  ".join(models)
    generics_str = "\n\n ".join(generics)

    text = """
# START AUTO GENERATED

{}

# ----------METHODS-----------

# Methods

{}

# {} methods

# ----------MODELS-----------

# Models

defmodule Model do
  @moduledoc \"\"\"
  Telegram API Model structures
  \"\"\"

  {}

  # {} models

  {}

  # {} generics
end

# END AUTO GENERATED
""".format(header, methods_str, len(methods), models_str, len(models), generics_str, len(generics))

    return text


def region(text):
    """The generated region of a file, so a difference outside it is not read as spec drift."""
    return text[text.find(START_MARKER):text.find(END_MARKER)]


def check(version):
    """Regenerate into a temporary directory and compare it with the committed file, so drift fails
    here and the working tree stays as it was. The comparison cannot be against stdout: --dry-run
    prints the text before mix format shapes it, one long line per model, while the committed region
    is already formatted, so the two differ everywhere on a clean tree and the numbers mean nothing.

    Only the file is copied out; mix format runs in this checkout, whose .formatter.exs and Styler
    plugin decide how the result is shaped, exactly as a normal generation. The checkout is not
    touched beyond the dependency compilation any mix task does, and the generation itself writes
    into the temporary directory."""
    with open("lib/ex_gram.ex") as f:
        committed = f.read()

    with tempfile.TemporaryDirectory() as tmp:
        target = os.path.join(tmp, "ex_gram.ex")
        shutil.copyfile("lib/ex_gram.ex", target)
        maybe_replace(generate(version), target)
        with open(target) as f:
            produced = f.read()

    if produced == committed:
        print("lib/ex_gram.ex matches {}@{}".format(API_REPO, version))
        return 0

    diff = list(
        difflib.unified_diff(
            committed.splitlines(), produced.splitlines(), "lib/ex_gram.ex", "regenerated", n=0, lineterm=""
        )
    )
    regions = sum(1 for line in diff if line.startswith("@@"))
    removed = sum(1 for line in diff if line.startswith("-") and not line.startswith("---"))
    added = sum(1 for line in diff if line.startswith("+") and not line.startswith("+++"))
    shown = 40
    print("\n".join(diff[:shown]))
    if len(diff) > shown:
        print("... {} of {} diff lines shown".format(shown, len(diff)))
    remedy = "Regenerate with --spec-version {} and commit the result".format(version)
    if region(produced) == region(committed):
        # Everything outside the region is copied from the committed file, so a difference there is
        # whitespace the generator normalises, not the spec moving.
        remedy = "The generated region matches, so this is whitespace outside it: run mix format"
    print(
        "drift against {}@{}: regions {}, lines removed {}, lines added {}. {}".format(
            API_REPO, version, regions, removed, added, remedy
        )
    )
    return 1


def main():
    args = parse_args()
    version = args.spec_version or SPEC_VERSION

    if args.check:
        raise SystemExit(check(version))

    text = generate(version)
    print(text)

    if not args.dry_run:
        maybe_replace(text)

if __name__ == "__main__":
    main()
