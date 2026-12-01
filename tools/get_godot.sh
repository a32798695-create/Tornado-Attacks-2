#!/usr/bin/env bash
# Downloads the official Godot 4.7-stable Linux binary to /usr/local/bin/godot (dev containers / CI).
set -euo pipefail
VER="4.7-stable"
if command -v godot >/dev/null && godot --version | grep -q "^4.7"; then
  command -v godot; exit 0
fi
TMP="$(mktemp -d)"
curl -sSL -o "$TMP/godot.zip" "https://github.com/godotengine/godot/releases/download/${VER}/Godot_v${VER}_linux.x86_64.zip"
unzip -q -o "$TMP/godot.zip" -d "$TMP"
install -m 755 "$TMP/Godot_v${VER}_linux.x86_64" /usr/local/bin/godot
rm -rf "$TMP"
command -v godot
