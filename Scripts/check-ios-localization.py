"""Validate the checked-in catalogs or the files inside a built IPA."""
import argparse
import json
import plistlib
import re
import zipfile
from collections import Counter
from pathlib import Path

SOURCE = Path("Native/Localization")
TABLES = ("Localizable.strings", "Localizable.stringsdict", "InfoPlist.strings")
PAIR = re.compile(r'^("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*");$')
PLACEHOLDER = re.compile(r"%(?:\d+\$)?(?:[+.\d]*)(lld|@|f|%)")


def read_table(data):
    table = {}
    for line in data.decode("utf-8").splitlines():
        key, value = map(json.loads, PAIR.fullmatch(line).groups())
        if key in table or not value:
            raise ValueError(f"Duplicate key or empty value: {key}")
        table[key] = value
    return table


def check_tables(read):
    english = read_table(read("en", "Localizable.strings"))
    russian = read_table(read("ru", "Localizable.strings"))
    assert english.keys() == russian.keys()
    for key in english:
        assert Counter(PLACEHOLDER.findall(english[key])) == Counter(PLACEHOLDER.findall(russian[key])), key

    plurals = [plistlib.loads(read(language, "Localizable.stringsdict")) for language in ("en", "ru")]
    assert plurals[0].keys() == plurals[1].keys()
    assert not english.keys() & plurals[0].keys()
    for plural, categories in zip(plurals, (("one", "other"), ("one", "few", "many", "other"))):
        for key, entry in plural.items():
            assert entry["NSStringLocalizedFormatKey"] == "%#@count@", key
            for category in categories:
                assert PLACEHOLDER.findall(entry["count"][category]) == ["lld"], (key, category)

    assert read_table(read("en", "InfoPlist.strings")).keys() == read_table(read("ru", "InfoPlist.strings")).keys()
    return english.keys() | plurals[0].keys()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--ipa", type=Path)
    args = parser.parse_args()
    if args.ipa:
        with zipfile.ZipFile(args.ipa) as archive:
            read = lambda language, table: archive.read(f"Payload/MagicTiles.app/{language}.lproj/{table}")
            check_tables(read)
            for language in ("en", "ru"):
                for table in TABLES:
                    assert read(language, table) == (SOURCE / f"{language}.lproj" / table).read_bytes()
    else:
        keys = check_tables(lambda language, table: (SOURCE / f"{language}.lproj" / table).read_bytes())
        explicit = re.compile(r'L10n\.(?:text|format|count)\(("(?:[^"\\]|\\.)*")')
        for path in Path("Native").rglob("*.swift"):
            for key in map(json.loads, explicit.findall(path.read_text(encoding="utf-8"))):
                assert key in keys, (path, key)
        print(f"Checked {len(keys)} English and Russian localization keys")


if __name__ == "__main__":
    main()
