"""Inject an authorized app's credentials at build time; never print values."""
import os
import pathlib
import plistlib
import re
import sys

def main():
    path = pathlib.Path(sys.argv[1])
    api_id = os.environ.get("MT_TELEGRAM_API_ID", "").strip()
    api_hash = os.environ.get("MT_TELEGRAM_API_HASH", "").strip()
    if not api_id and not api_hash:
        if os.environ.get("MT_TELEGRAM_REQUIRE_BUNDLED") == "1":
            raise SystemExit("Authorized Telegram configuration is missing from build secrets.")
        print("Telegram bundled configuration absent; manual setup remains available.")
        return
    if not re.fullmatch(r"[1-9][0-9]{0,9}", api_id) or not 0 < int(api_id) <= 2147483647 or int(api_id) == 17349 or not re.fullmatch(r"[0-9a-fA-F]{32}", api_hash):
        raise SystemExit("Invalid Telegram application configuration; use an authorized non-test API pair.")
    with path.open("rb") as source:
        plist = plistlib.load(source)
    plist.update(MTTelegramAPIID=api_id, MTTelegramAPIHash=api_hash)
    with path.open("wb") as destination:
        plistlib.dump(plist, destination)
    print("Telegram bundled configuration installed.")

if __name__ == "__main__":
    main()
