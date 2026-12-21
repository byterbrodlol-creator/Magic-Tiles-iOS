#!/usr/bin/env bash
# Stage verified public source archives only. Never builds, enables or bundles native MEGA.
set -euo pipefail
umask 077
app=$(cd "$(dirname "$0")/.." && pwd -P)
usage(){ echo "Usage: $0 OUTSIDE_REPOSITORY_DIRECTORY [--offline-from VERIFIED_DOWNLOAD_DIRECTORY]" >&2; exit 64; }
[[ $# == 1 || $# == 3 ]] || usage
local_sources=
if [[ $# == 3 ]]; then
    [[ "$2" == --offline-from && -d "$3" ]] || usage
    local_sources=$(cd "$3" && pwd -P)
fi
out=$(python3 - "$1" "$app/.." <<'PY'
import pathlib, sys
target=pathlib.Path(sys.argv[1]).absolute()
resolved=target.resolve()
repo=pathlib.Path(sys.argv[2]).resolve()
if target.exists() or target.is_symlink() or resolved==repo or repo in resolved.parents or not resolved.parent.is_dir():
    sys.exit("Choose a new output directory outside the repository, with an existing parent directory.")
print(resolved)
PY
)
stage=$(mktemp -d "$(dirname "$out")/.mega-review.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
lock="$app/optional/mega/sources.lock"
verified=0
while IFS='|' read -r sha bytes name primary fallback; do
    [[ -z "$sha" || "$sha" == \#* ]] && continue
    [[ "$sha" =~ ^[0-9a-f]{64}$ && "$bytes" =~ ^[1-9][0-9]*$ && "$name" =~ ^[A-Za-z0-9._-]+$ && "$primary" == https://* ]] || exit 65
    dest="$stage/$name"
    if [[ -n "$local_sources" ]]; then
        src="$local_sources/$name"
        [[ -f "$src" && ! -L "$src" ]] || { echo "Missing or nonregular offline archive: $name" >&2; exit 66; }
        [[ $(wc -c <"$src") -eq "$bytes" ]] || { echo "Unexpected byte length: $name" >&2; exit 68; }
        cp -- "$local_sources/$name" "$dest"
    else
        fetch(){ curl --disable --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --tlsv1.2 \
                       --connect-timeout 15 --max-time 180 --max-filesize "$bytes" --output "$dest" "$@"; }
        if ! fetch "$primary"; then
            [[ "$fallback" == https://api.github.com/repos/* ]] || exit 67
            fetch -H 'Accept: application/octet-stream' "$fallback?download=1"
        fi
    fi
    [[ $(wc -c <"$dest") -eq "$bytes" ]] || { echo "Unexpected byte length: $name" >&2; exit 68; }
    printf '%s  %s\n' "$sha" "$name" >> "$stage/SHA256SUMS"
    ((verified+=1))
done < "$lock"
[[ "$verified" == 3 ]] || exit 69
(cd "$stage" && sha256sum --strict -c SHA256SUMS)
cp -- "$lock" "$stage/sources.lock"
# Treat a concurrent destination creation as failure; never overwrite it.
mv -nT -- "$stage" "$out"
[[ ! -e "$stage" ]] || exit 70
trap - EXIT
printf 'Verified review sources at %s. No SDK was built, installed, or enabled.\n' "$out"
