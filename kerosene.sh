#!/bin/bash
# Installs Kerosene — or any mod with the same layout — into the Wine prefix's
# mods folder, %LOCALAPPDATA%\victory\mods, which `victory.exe run` reads:
#
#   ./kerosene.sh Kerosene-0.9.1-alpha-victory-darner.zip
#   ./kerosene.sh --dir /path/to/unpacked/mods
#   ./kerosene.sh --list
#   ./kerosene.sh --remove
#
# The zip is the one from Kerosene's Releases (the -victory-darner one; the
# -larp one is laid out for larp and does not fit this folder). Nothing here
# is downloaded: give it the file you already have.
set -euo pipefail
self=$(readlink -f "$0")
source "$(dirname "$self")/env.sh"

usage() {
  echo "usage: kerosene.sh <Kerosene-...-victory-darner.zip> | --dir <folder> | --list | --remove"
}

# The prefix's mods folder: %LOCALAPPDATA%\victory\mods of its first user.
prefix=${WINEPREFIX:?}
mods=
for user in "$prefix"/drive_c/users/*; do
  if [ -d "$user/AppData/Local" ]; then mods=$user/AppData/Local/victory/mods; break; fi
done
if [ -z "$mods" ]; then
  echo "no Wine user in $prefix: run ./run.sh play once (it creates the prefix), then again"
  exit 1
fi

installed() {
  local any=0
  [ -f "$mods/ViceHook.dll" ] && { echo "  ViceHook.dll   the script hook"; any=1; }
  local f
  for f in "$mods"/*.asi; do
    [ -e "$f" ] || continue
    echo "  $(basename "$f")   plugin"
    any=1
  done
  [ -d "$mods/Kerosene" ] && { echo "  Kerosene/      its data folder"; any=1; }
  return $((1 - any))
}

case ${1:-} in
  --list)
    echo "mods folder: $mods"
    installed || echo "  (nothing installed)"
    exit 0
    ;;
  --remove)
    if [ ! -d "$mods" ]; then echo "nothing installed ($mods does not exist)"; exit 0; fi
    rm -f "$mods/ViceHook.dll" "$mods"/*.asi
    rm -rf "$mods/Kerosene"
    echo "removed: $mods"
    exit 0
    ;;
  --dir)
    [ -d "${2:-}" ] || { usage; exit 1; }
    src=$(readlink -f "$2")
    ;;
  "")
    usage
    exit 1
    ;;
  -*)
    usage
    exit 1
    ;;
  *)
    [ -f "$1" ] || { echo "no such file: $1"; exit 1; }
    command -v unzip >/dev/null || { echo "unzip is required"; exit 1; }
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    unzip -q -o "$1" -d "$tmp"
    # The zip keeps its files in `mods/`; some are wrapped in a folder of
    # their own, so look a few levels down for the one with the hook in it.
    src=
    while IFS= read -r d; do
      if [ -f "$d/ViceHook.dll" ]; then src=$d; break; fi
    done < <(find "$tmp" -maxdepth 4 -type d -iname mods | sort)
    if [ -z "$src" ]; then
      echo "$1 has no mods folder with ViceHook.dll in it:"
      echo "  the -victory-darner zip is the one for this launcher"
      exit 1
    fi
    ;;
esac

mkdir -p "$mods"
cp -a "$src"/. "$mods"/
echo "installed into $mods"
installed || echo "  (nothing was copied)"

if [ -f "$mods/ViceHook.dll" ] && compgen -G "$mods/*.asi" >/dev/null; then
  echo
  echo "Start it with ./run.sh play; Kerosene says it is ready and F7 opens the menu"
  echo "(ViceHook.log sits in that folder, Kerosene's settings in Kerosene/settings.ini)."
  echo "VICTORY_MODS=0 in run.conf turns mods off again."
else
  echo "warning: no ViceHook.dll or .asi in $src: Kerosene will not start" >&2
fi
