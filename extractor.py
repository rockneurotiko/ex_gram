#!/usr/bin/env python3

import argparse
import os

import requests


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


def get_definition(version):
    url = "https://raw.githubusercontent.com/{}/{}/{}".format(API_REPO, version, API_FILE)
    response = requests.get(url)
    response.raise_for_status()
    return response.json()


def commit_and_date(version):
    """The commit the version resolves to and its date, so the header names the immutable commit
    that was used and the same version always renders the same text."""
    url = "https://api.github.com/repos/{}/commits/{}".format(API_REPO, version)
    response = requests.get(url)
    response.raise_for_status()
    commit = response.json()
    return commit["sha"], commit["commit"]["committer"]["date"][:10]


def maybe_replace(text):
    with open("lib/ex_gram.ex", "r") as f:
        current = f.read()

    start_marker = "# START AUTO GENERATED"
    end_marker = "# END AUTO GENERATED"
    if start_marker not in current or end_marker not in current:
        raise SystemExit("lib/ex_gram.ex has no generated region markers, refusing to overwrite it")

    start = current[:current.find(start_marker)].strip()
    end = current[current.find(end_marker) + len(end_marker):]

    with open("lib/ex_gram.ex", "w") as f:
        f.write(start + text + end)

    if os.system("mix format lib/ex_gram.ex") != 0:
        with open("lib/ex_gram.ex", "w") as f:
            f.write(current)
        raise SystemExit("mix format failed, lib/ex_gram.ex is left as it was")


def parse_args():
    parser = argparse.ArgumentParser(description="Generate the ExGram methods and models from the Telegram Bot API spec.")
    parser.add_argument(
        "--spec-version",
        required=True,
        help="Commit or tag of {} to generate from, for example {}.".format(API_REPO, "0.9.6"),
    )
    parser.add_argument("--dry-run", action="store_true", help="Print the result without writing lib/ex_gram.ex.")
    return parser.parse_args()


def main():
    args = parse_args()
    definition = get_definition(args.spec_version)
    commit, date = commit_and_date(args.spec_version)
    # A tag or an abbreviated commit is named next to the full commit it resolved to.
    pin = commit if commit.startswith(args.spec_version) else "{} ({})".format(args.spec_version, commit)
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

    print(text)

    if not args.dry_run:
        maybe_replace(text)

if __name__ == "__main__":
    main()
