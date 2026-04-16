#!/bin/bash
# Apply Tale Stars performance + stability patches to an extracted IPA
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

echo "Applying performance + stability patches to $TARGET..."

# Config files
cp "$PATCHES/client_globals.csv" "$TARGET/res/csv_client/client_globals.csv"
echo "  [OK] client_globals.csv - particles, memory, frame rate, network, iPad"

cp "$PATCHES/sounds.csv" "$TARGET/res/csv_client/sounds.csv"
echo "  [OK] sounds.csv - concurrent sound limits + 999 missing file fixes"

cp "$PATCHES/effects.csv" "$TARGET/res/csv_client/effects.csv"
echo "  [OK] effects.csv - screen shake limits"

cp "$PATCHES/music.csv" "$TARGET/res/csv_client/music.csv"
echo "  [OK] music.csv - removed 4 missing battle music references"

cp "$PATCHES/Info.plist" "$TARGET/Info.plist"
echo "  [OK] Info.plist - debug logging off, iPad ProMotion enabled"

cp "$PATCHES/supercell_id_config.json" "$TARGET/res/supercell_id_config.json"
echo "  [OK] supercell_id_config.json - fixed domains, disabled preloading"

cp "$PATCHES/tale_tiles.csv" "$TARGET/res/tale/csv_logic/tiles.csv"
echo "  [OK] tale/tiles.csv - fixed 'surbway' typo causing missing animation"

cp "$PATCHES/tiles_root.csv" "$TARGET/res/csv_logic/tiles.csv"
echo "  [OK] csv_logic/tiles.csv - fixed 'surbway' typo (dup CSV)"

cp "$PATCHES/projectiles_skin_root.csv" "$TARGET/res/csv_logic/projectiles_skin.csv"
echo "  [OK] csv_logic/projectiles_skin.csv - fixed 'surbway' typo"

cp "$PATCHES/projectiles_skin_tale.csv" "$TARGET/res/tale/csv_logic/projectiles_skin.csv"
echo "  [OK] tale/projectiles_skin.csv - fixed 'surbway' typo"

cp "$PATCHES/area_effects_root.csv" "$TARGET/res/csv_logic/area_effects.csv"
echo "  [OK] csv_logic/area_effects.csv - fixed 'surbway' typo"

# Shaders
for shader in "$PATCHES"/*.fsh "$PATCHES"/*.vsh; do
    filename=$(basename "$shader")
    cp "$shader" "$TARGET/res/shader/$filename"
done
echo "  [OK] All 26 shaders - mediump precision for 2x GPU speed"

# Remove macOS junk
rm -rf "$1/__MACOSX"
echo "  [OK] Removed __MACOSX metadata junk"

echo ""
echo "All patches applied successfully!"
echo "Repackage with: cd $1 && zip -r ../TaleStars-fixed.ipa Payload/"
