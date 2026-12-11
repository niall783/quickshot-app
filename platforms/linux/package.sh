#!/bin/sh
set -eu

linux_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$linux_dir/../.." && pwd)
version=$(PYTHONPATH="$linux_dir" python3 -c 'from quickshot_linux import VERSION; print(VERSION)')
output="$root/dist/linux"
mkdir -p "$output"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
package="$scratch/package"
install -d "$package/DEBIAN" "$package/usr/bin" "$package/usr/lib/quickshot-linux/quickshot_linux" \
    "$package/usr/share/applications" "$package/usr/share/icons/hicolor/512x512/apps"
install -m 755 "$linux_dir/quickshot-linux" "$package/usr/bin/quickshot-linux"
install -m 644 "$linux_dir"/quickshot_linux/*.py "$package/usr/lib/quickshot-linux/quickshot_linux/"
install -m 644 "$linux_dir/com.quickshot.app.desktop" "$package/usr/share/applications/"
install -m 644 "$root/Resources/Quickshot-icon.png" "$package/usr/share/icons/hicolor/512x512/apps/com.quickshot.app.png"
cat > "$package/DEBIAN/control" <<CONTROL
Package: quickshot-linux
Version: $version
Section: graphics
Priority: optional
Architecture: all
Maintainer: QuickShot maintainers
Depends: python3 (>= 3.10), python3-gi, python3-gi-cairo, gir1.2-gtk-4.0 (>= 4.10)
Recommends: xdg-desktop-portal
Description: QuickShot desktop screenshot evidence editor
 Capture screenshots, add editable marks and export PNG and PDF attachments.
CONTROL
dpkg-deb --root-owner-group --build "$package" "$scratch/quickshot-linux.deb"
mv "$scratch/quickshot-linux.deb" "$output/quickshot-linux_${version}_all.deb"
printf 'Package: %s\n' "$output/quickshot-linux_${version}_all.deb"
