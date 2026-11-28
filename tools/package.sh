#!/bin/sh
# Builds the release zip: dist/Uncharted-<version>.zip, with one top folder
# `Uncharted` that holds only the files the game needs. Tests, tools, and docs
# stay out (see .gitattributes). The zip comes from the last commit, not from
# the working tree.
#
# Usage: tools/package.sh
set -eu

cd "$(dirname "$0")/.."
version=$(sed -n 's/^## Version: *//p' Uncharted.toc | tr -d '\r')
[ -n "$version" ] || { echo "No '## Version:' line in Uncharted.toc" >&2; exit 1; }

zip="dist/Uncharted-$version.zip"
mkdir -p dist
rm -f "$zip"
git archive --format=zip --prefix=Uncharted/ -o "$zip" HEAD

# Validate the zip: the exact file list, and each file the .toc loads.
expected="Uncharted/
Uncharted/Core.lua
Uncharted/Data.lua
Uncharted/LICENSE
Uncharted/README.md
Uncharted/Uncharted.lua
Uncharted/Uncharted.toc
Uncharted/dot.tga"
actual=$(unzip -Z1 "$zip" | LC_ALL=C sort)
if [ "$actual" != "$(printf '%s\n' "$expected" | LC_ALL=C sort)" ]; then
  echo "Unexpected files in $zip:" >&2
  echo "$actual" >&2
  exit 1
fi
for file in $(grep -v '^##' Uncharted.toc | tr -d '\r' | grep -v '^$'); do
  echo "$actual" | grep -qx "Uncharted/$file" || { echo "$file is in Uncharted.toc but not in $zip" >&2; exit 1; }
done

echo "$zip ($(wc -c < "$zip" | tr -d ' ') bytes)"
