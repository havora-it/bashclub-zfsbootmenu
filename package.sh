#!/bin/sh
# Paket bashclub-zfsbootmenu aus dem Ergebnis von build.sh bauen, in einem
# Container debian:<suite>.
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
	deb=deb$(cut -d. -f1 /etc/debian_version)
	version="$ZBM_VERSION+zfs$ZFS_VERSION+$deb+b$BUILD_NUMBER"
	root=/tmp/pkg
	lib=$root/usr/lib/bashclub-zfsbootmenu
	mkdir -p "$root/DEBIAN" "$lib" "$root/usr/sbin" "$root/usr/share/doc/bashclub-zfsbootmenu"
	(cd /zbm && sha256sum -c SHA256SUMS >/dev/null)
	for f in zfsbootmenu.EFI vmlinuz-bootmenu initramfs-bootmenu.img memtest86+x64.efi memtest86+x64.bin SHA256SUMS VERSION; do
		install -m 0644 "/zbm/$f" "$lib/$f"
	done
	# Fähigkeiten des Images für andere Pakete (bashclub-be prüft probe-boot)
	printf '%s\n' probe-boot >"$lib/features"
	install -m 0755 /src/package/bashclub-zbm-update "$root/usr/sbin/"
	install -m 0755 /src/package/postinst "$root/DEBIAN/"
	install -m 0644 /src/package/triggers "$root/DEBIAN/"
	install -m 0644 /src/LICENSE "$root/usr/share/doc/bashclub-zfsbootmenu/copyright"
	cat >"$root/DEBIAN/control" <<C
Package: bashclub-zfsbootmenu
Version: $version
Architecture: amd64
Maintainer: bashclub <noreply@bashclub.org>
Depends: shim-signed, grub-efi-amd64-signed, efibootmgr, util-linux, openzfs-zfsutils | zfsutils-linux
Section: admin
Priority: optional
Installed-Size: $(du -sk "$root" | cut -f1)
Description: ZFSBootMenu von bashclub (signiert) auf allen ESPs des Boot-Pools
 Signiertes ZFSBootMenu $ZBM_VERSION mit eigenem Kernel und OpenZFS $ZFS_VERSION,
 bashclub-Startbild und Speichertest. bashclub-zbm-update bringt es bei jeder
 Aktualisierung auf jede ESP des Boot-Pools (UEFI mit shim, BIOS mit
 syslinux) und behält den vorigen Stand als eigenen Booteintrag.
C
	dpkg-deb --root-owner-group -Zxz -b "$root" "/out/bashclub-zfsbootmenu_${version}_amd64.deb" >/dev/null
	ls -l /out
'
