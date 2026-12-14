#!/bin/bash
# Build unsigned Pocket.ipa and Tools.ipa on Linux with xtool (no Mac needed), into ~/Downloads.
#
# One-time setup:
#   - Swift toolchain via swiftly (~/.local/share/swiftly), xtool AppImage on PATH (~/.local/bin/xtool)
#   - iOS SDK: xtool sdk install ~/Downloads/Xcode_<version>.xip
#   - On Arch: ~/.local/share/swiftly/compat holds Ubuntu-named libs the toolchain expects
#     (libncurses.so.6 -> libncursesw.so.6, Ubuntu 24.04 libxml2.so.2 + libicu 74).
#
# Usage: xtool/build.sh [Pocket|Tools]...   (default: both)
set -euo pipefail
export PATH="$HOME/.local/share/swiftly/bin:$HOME/.local/bin:$PATH"
export LD_LIBRARY_PATH="$HOME/.local/share/swiftly/compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
here="$(cd "$(dirname "$0")" && pwd)"
apps=("$@"); [ ${#apps[@]} -eq 0 ] && apps=(Pocket Tools)

# Version from the clock (always increases), unless VERSION / BUILD are given.
n=${BUILD:-$(date +%y%j%H%M)}
ver=${VERSION:-1.1.$(date +%y%m%d%H)}

# SwiftTerm's manifest drops its Apple/iOS sources whenever the *build machine* is Linux (it checks
# os(Linux) on the host). Keep a patched copy for cross-compiling to iOS.
st="$here/.vendor/SwiftTerm"
if [ ! -f "$st/.patched-1.99.6" ]; then
  rm -rf "$st"
  git clone -q --depth 1 --branch v1.99.6 https://github.com/migueldeicaza/SwiftTerm "$st" 2>/dev/null \
    || git clone -q --depth 1 --branch 1.99.6 https://github.com/migueldeicaza/SwiftTerm "$st"
  sed -i 's/^#if os(Linux) || os(Windows)$/#if false/' "$st/Package.swift"
  grep -q '^#if false$' "$st/Package.swift" || { echo "SwiftTerm manifest patch failed"; exit 1; }
  touch "$st/.patched-1.99.6"
fi

for app in "${apps[@]}"; do
  echo "== $app $ver"
  cd "$here/$app"
  python3 - "$ver" "$n" <<'EOF'
import plistlib, sys
p = plistlib.load(open('Info.plist', 'rb'))
p['CFBundleShortVersionString'], p['CFBundleVersion'] = sys.argv[1], sys.argv[2]
plistlib.dump(p, open('Info.plist', 'wb'))
EOF
  xtool dev build -c release --ipa 2>&1 | grep -vE "^\[[0-9]+/[0-9]+\] (Compiling|Emitting|Write|Building)" || { echo "$app build failed"; exit 1; }
  ipa=$(ls -t xtool/*.ipa | head -1)
  cp "$ipa" "$HOME/Downloads/$app.ipa"
  echo "-> ~/Downloads/$app.ipa ($(du -h "$HOME/Downloads/$app.ipa" | cut -f1))"
done
