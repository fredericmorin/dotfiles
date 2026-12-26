#!/bin/sh
# Builds and installs the plugin, then imports the layout. For a new Mac; see README.md.
set -e
cd "$(dirname "$0")"

if [ ! -d "/Applications/Elgato Stream Deck.app" ] || ! command -v npx >/dev/null; then
  echo "Run 'make brew' in the dotfiles folder first (Stream Deck app and Node)." >&2
  exit 1
fi
if ! command -v swiftc >/dev/null; then
  echo "Run 'xcode-select --install' first (Swift compiler)." >&2
  exit 1
fi

./deck/build.sh
open deck/in.fmor.deck.streamDeckPlugin
printf 'Confirm the plugin in the Stream Deck app, then press Enter to import the layout. '
read -r _
./layout.py open
