#!/usr/bin/env python3
"""Checks that the string catalogs are translated (01 › Accessibility and languages).

Every string in the app's, its Info.plist's, InternetBoxKit's and DemoRouter's catalogs needs German, French and
Italian, marked translated, with the same arguments as the English: a translation may put them in another order (%2$@
before %1$@), and a plural form may leave out the number, e.g. "un appareil". German is in Swiss spelling, without ß.

    python3 tools/check-strings.py
"""

import json
import re
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOGS = [
    "App/Resources/Localizable.xcstrings",
    "App/Resources/InfoPlist.xcstrings",
    "Packages/InternetBoxKit/Sources/InternetBoxKit/Resources/Localizable.xcstrings",
    "Packages/InternetBoxKit/Sources/DemoRouter/Resources/Localizable.xcstrings",
]
LANGUAGES = ["de", "fr", "it"]
SPECIFIER = re.compile(r"%(?:(\d+)\$)?(#@\w+@|@|ll[du]|l[duf]|[duf]|\.\d+f|%)")


def arguments(text):
    """The arguments a format uses, as (number, type): "%@ at %@" and "%2$@ at %1$@" both use (1, @) and (2, @)."""
    found = Counter()
    next_number = 1
    for match in SPECIFIER.finditer(text):
        position, kind = match.groups()
        if kind == "%":
            continue
        if kind.startswith("#@"):
            kind = "#@"
        number = int(position) if position else next_number
        next_number = number + 1
        found[(number, kind)] += 1
    return found


def forms(localization):
    """A localization's texts by form: "" for a plain one, the plural category, "device:<device>" for a device's
    wording, e.g. the iPad's, or a substitution's form."""
    texts = {}
    if "stringUnit" in localization:
        texts[""] = localization["stringUnit"]
    for category, variation in localization.get("variations", {}).get("plural", {}).items():
        texts[category] = variation["stringUnit"]
    for device, variation in localization.get("variations", {}).get("device", {}).items():
        texts[f"device:{device}"] = variation["stringUnit"]
    for name, substitution in localization.get("substitutions", {}).items():
        for category, variation in substitution.get("variations", {}).get("plural", {}).items():
            texts[f"{name}.{category}"] = variation["stringUnit"]
    return texts


def check(path):
    problems = []
    catalog = json.loads((ROOT / path).read_text())
    for key, entry in catalog["strings"].items():
        if entry.get("shouldTranslate") is False or not key:
            continue
        if entry.get("extractionState") == "stale":
            problems.append(f"{key!r}: no longer in the code; delete it")
            continue
        english = entry.get("localizations", {}).get("en")
        source = forms(english) if english else {}
        expected = arguments(source[""]["value"] if "" in source else key)
        for language in LANGUAGES:
            localization = entry.get("localizations", {}).get(language)
            if localization is None:
                problems.append(f"{key!r}: no {language}")
                continue
            for form, unit in forms(localization).items():
                where = f"{key!r} in {language}" + (f" ({form})" if form else "")
                if unit.get("state") != "translated":
                    problems.append(f"{where}: {unit.get('state')}, not translated")
                value = unit.get("value", "")
                if language == "de" and "ß" in value:
                    problems.append(f"{where}: ß, which Swiss German writes ss")
                if (form == "" or form.startswith("device:")) and arguments(value) != expected:
                    problems.append(f"{where}: arguments {sorted(arguments(value))}, not {sorted(expected)}")
                elif form and "." not in form:
                    if not set(arguments(value)) <= set(expected):
                        problems.append(f"{where}: arguments {sorted(arguments(value))}, not in {sorted(expected)}")
    return problems


def main():
    problems = [f"{path}: {problem}" for path in CATALOGS for problem in check(path)]
    for problem in problems:
        print(problem)
    if problems:
        print(f"{len(problems)} problems in the translations (01 › Accessibility and languages).", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
