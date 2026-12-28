#!/bin/sh
# Makes one small bundle for each color of the app icon that Settings offers for the Dock
# (Artwork/DockIconColors/*.icon). Each holds only the compiled icon and a program that does nothing: macOS then supplies its picture in the
# style chosen in System Settings, as for any other application.
# Usage: build-dock-icon-colors.sh <source folder> <destination folder> <deployment target> <bundle identifier>
set -eu
# actool works in a process of its own, which does not know the current folder.
source=$(cd "$1" && pwd -P) destination=$2 target=$3 identifier=$4
work=$(mktemp -d "${TMPDIR:-/tmp}/dock-icon-colors.XXXXXX")
trap 'rm -rf "${work:?}"' EXIT
mkdir -p "$destination"

make_color() {
    color=$1
    resources=$work/$color.app/Contents/Resources
    mkdir -p "$resources"
    xcrun actool "$source/$color.icon" --compile "$resources" --app-icon "$color" \
        --platform macosx --minimum-deployment-target "$target" --optimization space --errors --warnings \
        --output-partial-info-plist "$work/$color.plist" --output-format human-readable-text \
        > "$work/$color.log" 2>&1 || { cat "$work/$color.log" >&2; return 1; }
    for file in Assets.car "$color.icns"; do
        [ -s "$resources/$file" ] || { cat "$work/$color.log" >&2; echo "error: no $file for the Dock icon $color" >&2; return 1; }
    done
    # macOS crosses out the icon of an application that it cannot open, so each has a program, which does nothing.
    mkdir "$work/$color.app/Contents/MacOS"
    printf '#!/bin/sh\nexit 0\n' > "$work/$color.app/Contents/MacOS/$color"
    chmod 755 "$work/$color.app/Contents/MacOS/$color"
    plutil -create xml1 "$work/$color.app/Contents/Info.plist"
    for entry in "CFBundleIdentifier $identifier.DockIcon.$color" "CFBundleName $color" "CFBundlePackageType APPL" \
        "CFBundleExecutable $color" "CFBundleVersion 1" "CFBundleIconFile $color" "CFBundleIconName $color"; do
        plutil -insert "${entry%% *}" -string "${entry#* }" "$work/$color.app/Contents/Info.plist"
    done
    plutil -insert LSUIElement -bool true "$work/$color.app/Contents/Info.plist"
    plutil -insert LSArchitecturePriority -json '["arm64", "x86_64"]' "$work/$color.app/Contents/Info.plist"
}

jobs=
for icon in "$source"/*.icon; do
    make_color "$(basename "$icon" .icon)" &
    jobs="$jobs $!"
done
# Every one is waited for, also after a failure: they all work in the folder removed at the end.
failed=0
for job in $jobs; do wait "$job" || failed=1; done
[ "$failed" = 0 ] || exit 1
# A color no longer in the sources does not stay in a folder built earlier.
for old in "$destination"/*.app; do
    [ ! -d "$old" ] || [ -d "$work/$(basename "$old")" ] || rm -rf "$old"
done
for bundle in "$work"/*.app; do
    ditto "$bundle" "$destination/$(basename "$bundle")"
done
