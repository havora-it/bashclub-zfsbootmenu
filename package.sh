#!/bin/sh
# Paket bashclub-zfsbootmenu (bzw. das der Marke, BRAND im Ergebnis von
# build.sh) aus dem Ergebnis von build.sh bauen, in einem Container
# debian:<suite>. Ein anderer Paketname als bashclub-zfsbootmenu ersetzt es
# (Provides, Conflicts, Replaces), mit denselben Pfaden und demselben
# bashclub-zbm-update: ein Wechsel per apt ist ein normales Update der ESPs.
#
#   package.sh <suite> <zbm-ergebnis> <ausgabe>
#   z. B. package.sh trixie /root/zbm-out /root/debs
#
# Version: <ZBM-Version>+zfs<OpenZFS-Version>+deb<n>+b<BUILD_NUMBER>, z. B.
# 3.1.0+zfs2.4.4+deb13+b5; der Zähler (CI: Laufnummer) macht jeden Neubau zu
# einer höheren Version. ZBM- und OpenZFS-Version stehen in VERSION neben
# dem Image (build.sh).
set -eu
suite=$1
zbm=$(cd "$2" && pwd)
mkdir -p "$3"
out=$(cd "$3" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
podman run --rm -v "$here:/src:ro,z" -v "$zbm:/zbm:ro,z" -v "$out:/out:z" -e BUILD_NUMBER="${BUILD_NUMBER:-0}" \
	"docker.io/library/debian:$suite" sh -euc '
	. /zbm/VERSION
	. /zbm/BRAND
	pkg=$ZBM_PACKAGE
	deb=deb$(cut -d. -f1 /etc/debian_version)
	version="$ZBM_VERSION+zfs$ZFS_VERSION+$deb+b$BUILD_NUMBER"
	root=/tmp/pkg
	lib=$root/usr/lib/bashclub-zfsbootmenu
	mkdir -p "$root/DEBIAN" "$lib" "$root/usr/sbin" "$root/usr/share/doc/$pkg"
	(cd /zbm && sha256sum -c SHA256SUMS >/dev/null)
	for f in zfsbootmenu.EFI vmlinuz-bootmenu initramfs-bootmenu.img memtest86+x64.efi memtest86+x64.bin SHA256SUMS VERSION; do
		install -m 0644 "/zbm/$f" "$lib/$f"
	done
	# Fähigkeiten des Images für andere Pakete (bashclub-be prüft probe-boot)
	echo probe-boot >"$lib/features"
	install -m 0755 /src/package/bashclub-zbm-update "$root/usr/sbin/"
	install -m 0755 /src/package/postinst "$root/DEBIAN/"
	install -m 0644 /src/package/triggers "$root/DEBIAN/"
	# Lizenzen maschinenlesbar (DEP-5); das Image enthält Debian-Pakete (Kernel,
	# Werkzeuge) und OpenZFS, Liste in image-packages, Quellen im Manifest
	doc=$root/usr/share/doc/$pkg
	sources=$(echo "$ZBM_SOURCES" | sed -e "s|@PACKAGE@|$pkg|g" -e "s|@VERSION@|$version|g")
	install -m 0644 /zbm/PACKAGES "$doc/image-packages"
	cat >"$doc/copyright" <<C
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: bashclub-zfsbootmenu
Upstream-Contact: Thorsten Spille <thorsten@bashclub.org>
Source: https://code.bashclub.org/bashclub/bashclub-zfsbootmenu
Comment: Quellcode zu genau dieser Version (Skripte, ZFSBootMenu und alle
 Pakete im Image): $sources

Files: *
Copyright: 2026 Thorsten Spille <thorsten@bashclub.org> und bashclub-Mitwirkende
License: GPL-3.0-or-later

Files: usr/lib/bashclub-zfsbootmenu/*
Copyright: ZFSBootMenu-Autoren, OpenZFS-Autoren, Linux-Autoren, Debian
License: MIT and OFL-1.1 and CDDL-1.0 and GPL-2
Comment: Die Images enthalten ZFSBootMenu $ZBM_VERSION (MIT), OpenZFS $ZFS_VERSION
 (CDDL-1.0), die Schrift Terminus (OFL-1.1), den Debian-Kernel (GPL-2), memtest86+ (GPL-2) und Werkzeuge
 aus den Debian-Paketen in /usr/share/doc/$pkg/image-packages
 (Lizenzen siehe deren copyright-Dateien, Quellen im Manifest oben).
$(if [ -s /zbm/COPYRIGHT.brand ]; then echo; cat /zbm/COPYRIGHT.brand; fi)

License: GPL-3.0-or-later
$(sed -e "s/^$/./" -e "s/^/ /" /src/LICENSE)

License: MIT
$(sed -e "s/^$/./" -e "s/^/ /" /zbm/LICENSE.zfsbootmenu)

License: OFL-1.1
$(sed -e "s/^$/./" -e "s/^/ /" /zbm/LICENSE.zfsbootmenu-fonts)

License: GPL-2
 On Debian systems, the full text of the GNU General Public License
 version 2 can be found in /usr/share/common-licenses/GPL-2.

License: CDDL-1.0
 Common Development and Distribution License 1.0, Volltext in
 /usr/share/doc/openzfs-zfsutils/copyright bzw. https://opensource.org/license/cddl-1-0
C
	# Andere Marke: ersetzt bashclub-zfsbootmenu (gleiche Dateien), erfüllt
	# Abhängigkeiten darauf (Metapaket, bashclub-boot-env)
	replaces=""
	if [ "$pkg" != bashclub-zfsbootmenu ]; then
		replaces="Provides: bashclub-zfsbootmenu (= $version)
Conflicts: bashclub-zfsbootmenu
Replaces: bashclub-zfsbootmenu
"
	fi
	cat >"$root/DEBIAN/control" <<C
Package: $pkg
Version: $version
Architecture: amd64
Maintainer: $ZBM_MAINTAINER
Depends: shim-signed, grub-efi-amd64-signed, efibootmgr, util-linux, openzfs-zfsutils | zfsutils-linux
${replaces}Section: admin
Priority: optional
Installed-Size: $(du -sk "$root" | cut -f1)
Description: ZFSBootMenu von $ZBM_BRAND (signiert) auf allen ESPs des Boot-Pools
 Signiertes ZFSBootMenu $ZBM_VERSION mit eigenem Kernel und OpenZFS $ZFS_VERSION,
 Startbild und Farben von $ZBM_BRAND, Speichertest. bashclub-zbm-update bringt
 es bei jeder Aktualisierung auf jede ESP des Boot-Pools (UEFI mit shim, BIOS
 mit syslinux) und behält den vorigen Stand als eigenen Booteintrag.
C
	dpkg-deb --root-owner-group -Zxz -b "$root" "/out/${pkg}_${version}_amd64.deb" >/dev/null
	ls -l /out
'
