#!/bin/bash
# Apply Tale Stars performance patches to an extracted IPA
# Usage: ./apply_patches.sh <path_to_extracted_ipa>
#
# Example:
#   unzip TaleStars.ipa -d extracted/
#   ./apply_patches.sh extracted/
#   cd extracted && zip -r ../TaleStars-fixed.ipa Payload/

set -e

if [ -z "$1" ]; then
    echo "Usage: $0 <path_to_extracted_ipa_directory>"
    echo "The directory should contain a Payload/ folder"
    exit 1
fi

TARGET="$1/Payload/TaleStars.app"
PATCHES="$(dirname "$0")/patches"

if [ ! -d "$TARGET" ]; then
    echo "Error: $TARGET not found"
    exit 1
fi

echo "Applying performance patches to $TARGET..."

# Config files
cp "$PATCHES/client_globals.csv" "$TARGET/res/csv_client/client_globals.csv"
echo "  [OK] client_globals.csv - particles, memory, frame rate"

cp "$PATCHES/sounds.csv" "$TARGET/res/csv_client/sounds.csv"
echo "  [OK] sounds.csv - concurrent sound limits"

cp "$PATCHES/effects.csv" "$TARGET/res/csv_client/effects.csv"
echo "  [OK] effects.csv - screen shake limits"

cp "$PATCHES/Info.plist" "$TARGET/Info.plist"
echo "  [OK] Info.plist - debug logging disabled"

# Shaders
for shader in "$PATCHES"/*.fsh "$PATCHES"/*.vsh; do
    filename=$(basename "$shader")
    cp "$shader" "$TARGET/res/shader/$filename"
done
echo "  [OK] All 26 shaders - mediump precision"

echo ""
echo "All patches applied successfully!"
echo "Repackage with: cd $1 && zip -r ../TaleStars-fixed.ipa Payload/"
