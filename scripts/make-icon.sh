#!/bin/zsh
# Compiles Packaging/AppIcon.icon, the icon's SVG layers (open it in Icon Composer to edit), into what the app and the
# READMEs carry: Assets.car, with the light, dark, tinted and clear icons, AppIcon.icns and .github/assets/icon.png.
# Run it after changing the icon. Needs Xcode 26 or later.
set -euo pipefail
cd "${0:A:h}/.."

OUT=$(mktemp -d)
trap 'rm -r "$OUT"' EXIT
# The whole path: actool's helper outlives it, in the folder it was first started from.
xcrun actool "$PWD/Packaging/AppIcon.icon" --compile "$OUT" --app-icon AppIcon --platform macosx --minimum-deployment-target 26.0 \
    --output-partial-info-plist "$OUT/Info.plist" --output-format human-readable-text --errors --warnings
iconutil -c iconset "$OUT/AppIcon.icns" -o "$OUT/AppIcon.iconset"
cp "$OUT/Assets.car" "$OUT/AppIcon.icns" Packaging/
cp "$OUT/AppIcon.iconset/icon_128x128@2x.png" .github/assets/icon.png
