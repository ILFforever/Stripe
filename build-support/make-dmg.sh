#!/bin/sh
# Packs build/Stripe.app and a shortcut to Applications into a disk image:
#   build-support/make-dmg.sh build/Stripe.dmg
set -e
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
cp -R build/Stripe.app "$folder/"
ln -s /Applications "$folder/Applications"
hdiutil create -quiet -volname Stripe -srcfolder "$folder" -ov -format UDZO "$1"
hdiutil verify -quiet "$1"
echo "$1"
