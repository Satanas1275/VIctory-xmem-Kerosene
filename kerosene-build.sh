#!/bin/bash
# Builds Kerosene.asi from the Kerosene source with the MSVC SDK that ships in
# deps/msvc (clang-cl + lld-link, /winsysroot), exactly as Kerosene's build.bat
# does with Visual Studio: /std:c++17 /O2 /EHsc /MT /utf-8, static CRT.
#
#   ./kerosene-build.sh              build and install
#   ./kerosene-build.sh --no-install build only
#   ./kerosene-build.sh --restore    put the released Kerosene.asi back
#
# No Visual Studio is needed and nothing MinGW-built ends up in the .asi: it is
# the same target, headers and CRT as the release, which is what keeps the
# overlay's text and layout identical.
#
# Why this exists: the Multiplayer page lives in Kerosene (src/multi.cpp), and a
# menu page cannot be added to a compiled .asi from outside.  The released .asi
# is kept as Kerosene.asi.release on the first install.
set -euo pipefail
self=$(readlink -f "$0")
root=$(dirname "$self")
source "$root/env.sh"

src=${KEROSENE_SRC:-$root/../Kerosene}
sdk=$root/deps/msvc
out=$root/target/kerosene

usage() {
  echo "usage: kerosene-build.sh [--no-install|--restore]"
}

# The prefix's mods folder: %LOCALAPPDATA%\victory\mods of the user that has
# ViceHook.dll (Wine also has a Default profile), else of the first real one.
mods() {
  local prefix=${WINEPREFIX:?} user fallback=
  for user in "$prefix"/drive_c/users/*; do
    [ -d "$user/AppData/Local" ] || continue
    fallback=${fallback:-$user}
    if [ -f "$user/AppData/Local/victory/mods/ViceHook.dll" ]; then
      echo "$user/AppData/Local/victory/mods"
      return
    fi
  done
  echo "$fallback/AppData/Local/victory/mods"
}

if [ "${1:-}" = "--restore" ]; then
  d=$(mods)
  if [ ! -f "$d/Kerosene.asi.release" ]; then
    echo "no Kerosene.asi.release in $d: nothing to restore"
    exit 1
  fi
  cp -f "$d/Kerosene.asi.release" "$d/Kerosene.asi"
  echo "restored the released Kerosene.asi"
  exit 0
fi

case ${1:-} in
  ""|--no-install) ;;
  *) usage; exit 1 ;;
esac

if [ ! -f "$src/src/main.cpp" ]; then
  echo "Kerosene's source is not at $src (set KEROSENE_SRC to the folder holding src/)"
  exit 1
fi
if [ ! -d "$sdk/VC/Tools" ]; then
  echo "the MSVC SDK is missing from $sdk: run ./setup.sh (it stages deps/msvc)"
  exit 1
fi
for tool in clang-cl lld-link; do
  command -v "$tool" >/dev/null || { echo "$tool is missing: ./setup.sh lists it among the tools it needs"; exit 1; }
done

# clang-cl is driven exactly like build.bat's cl; -winsysroot points it (and
# lld-link) at deps/msvc instead of an installed Visual Studio.
cl() {
  env -u INCLUDE -u LIB -u LIBPATH clang-cl \
    --target=x86_64-pc-windows-msvc -fuse-ld=lld-link -winsysroot "$sdk" "$@"
}

mkdir -p "$out"
for f in "$out"/*.obj; do [ -e "$f" ] && rm -f "$f"; done

echo "building Kerosene.asi from $src..."
# The import library, from the SDK's own export list (build.bat does the same
# with MSVC's lib.exe).
lld-link /dll /noentry /nologo /machine:x64 /def:"$src/sdk/vicehook/ViceHook.def" \
  /implib:"$out/ViceHook.lib" /out:"$out/ViceHook.dll"
rm -f "$out/ViceHook.dll"

fails=0
for f in "$src"/src/*.cpp; do
  obj=$out/$(basename "$f" .cpp).obj
  if ! cl /nologo /c /std:c++17 /O2 /EHsc /MT /utf-8 /W0 /D_CRT_SECURE_NO_WARNINGS \
    /I"$src/src" /I"$src/sdk/vicehook/inc" "$f" "/Fo$obj" >"$obj.log" 2>&1; then
    echo "  failed: $(basename "$f")"
    head -6 "$obj.log"
    fails=$((fails + 1))
  fi
done
if [ "$fails" != 0 ]; then
  echo "$fails file(s) did not compile"
  exit 1
fi

cl /nologo /MT /LD "$out"/*.obj "$out/ViceHook.lib" user32.lib gdi32.lib \
  /link "/out:$out/Kerosene.asi" /machine:x64
echo "built $out/Kerosene.asi ($(du -h "$out/Kerosene.asi" | cut -f1))"

if [ "${1:-}" = "--no-install" ]; then
  exit 0
fi

d=$(mods)
if [ -z "$d" ]; then
  echo "no Wine user in $WINEPREFIX: run ./run.sh play once, then again"
  exit 1
fi
if [ ! -f "$d/ViceHook.dll" ]; then
  echo "ViceHook.dll is missing from $d: install Kerosene first (./kerosene.sh <zip>)"
  exit 1
fi
if [ ! -f "$d/Kerosene.asi.release" ]; then
  cp -f "$d/Kerosene.asi" "$d/Kerosene.asi.release"
  echo "kept the released Kerosene.asi as Kerosene.asi.release"
fi
cp -f "$out/Kerosene.asi" "$d/Kerosene.asi"
echo "installed: $d/Kerosene.asi (./kerosene-build.sh --restore puts the release back)"
