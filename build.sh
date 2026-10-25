#!/bin/sh
# Baut ein signiertes ZFSBootMenu-Image aus Debian-Kernel und den OpenZFS-
# Paketen von bashclub-zfs-kernel, in einem Container debian:<suite>
# (neue Debian-Versionen wie forky: andere Suite, Kernel-ABI und Pakete daraus).
#
#   build.sh <suite> <zbm-version> <kernel-abi> <deb-verzeichnis> <schlüssel> <ausgabe>
#   z. B. build.sh trixie 3.1.0 6.12.113+deb13-amd64 /root/out /root/keys /root/zbm-out
#
# <deb-verzeichnis>: Pakete aus bashclub-zfs-kernel (openzfs-*, Module)
# <schlüssel>: signing_key.pem, signing_key.x509 (MOK, wie für die Module)
# Ergebnis: zfsbootmenu.EFI (signiert, für shim als grubx64.efi, mit
# bashclub-Logo als Startbild), vmlinuz-bootmenu und initramfs-bootmenu.img
# (BIOS über syslinux), memtest86+x64.efi (signiert, eigener Booteintrag über
# shim) und memtest86+x64.bin (BIOS), SHA256SUMS, VERSION (für package.sh). Die Prüfsumme des
# ZBM-Quelltexts steht in versions/.
set -eu
suite=$1
version=$2
abi=$3
debs=$(cd "$4" && pwd)
keys=$(cd "$5" && pwd)
out=$6
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
out=$(cd "$out" && pwd)

# APT_PROXY (z. B. http://10.91.0.20:3142): Paket-Cache für apt im Container
podman run --rm -v "$here:/src:ro" -v "$debs:/debs:ro" -v "$keys:/keys:ro" -v "$out:/out" -e http_proxy="${APT_PROXY:-}" \
	-e VERSION="$version" -e ABI="$abi" "docker.io/library/debian:$suite" sh -euc '
	export DEBIAN_FRONTEND=noninteractive
	apt="apt-get -qq -y --no-install-recommends"
	apt-get update -qq
	$apt install ca-certificates curl make sbsigntool openssl \
		libsort-versions-perl libboolean-perl libyaml-pp-perl fzf mbuffer kexec-tools \
		dracut-core systemd-boot-efi bsdextrautils procps kmod binutils librsvg2-bin netpbm memtest86+ efibootmgr zstd >/dev/null
	# Debian-Kernel (von Debian signiert) und unsere Module dazu
	$apt install "linux-image-$ABI" >/dev/null
	cd /debs
	$apt install ./openzfs-zfs-modules-"$ABI"_*.deb ./openzfs-zfsutils_*.deb ./openzfs-zfs-dracut_*.deb \
		./openzfs-libnvpair3_*.deb ./openzfs-libuutil3_*.deb ./openzfs-libzfs7_*.deb \
		./openzfs-libzfsbootenv1_*.deb ./openzfs-libzpool7_*.deb >/dev/null

	mkdir -p /build && cd /build
	curl -sfLO "https://github.com/zbm-dev/zfsbootmenu/archive/refs/tags/v$VERSION.tar.gz"
	sha256sum -c "/src/versions/zfsbootmenu-$VERSION.sha256" >/dev/null
	tar xzf "v$VERSION.tar.gz"
	make -s -C "zfsbootmenu-$VERSION" core dracut >/dev/null

	# Startbild: bashclub-Logo auf Schwarz (der Stub zeichnet es mittig vor ZBM)
	rsvg-convert -w 640 --background-color=black /src/branding/bashclub-logo-horizontal-dark.svg \
		| pngtopnm -mix -background black | ppmtobmp -bpp 24 >/etc/zfsbootmenu/splash.bmp

	# Speichertest im Power-Menü (Strg+X): BootNext auf den UEFI-Eintrag
	# „bashclub memtest“; Skript und efibootmgr ins Image
	install -D -m 0755 /src/zbm/bashclub-memtest /libexec/bashclub-memtest
	mkdir -p /etc/zfsbootmenu/dracut.conf.d
	echo "install_items+=\" /libexec/bashclub-memtest /usr/bin/efibootmgr \"" >/etc/zfsbootmenu/dracut.conf.d/bashclub.conf
	menu=/usr/share/zfsbootmenu/libexec/zpowermenu
	sed -i "/^if execute=/i if [ -x /libexec/bashclub-memtest ] \&\& /libexec/bashclub-memtest --check; then\n    PROMPT+=(\"/libexec/bashclub-memtest:Speichertest / Memory test (memtest86+)\")\nfi\n" "$menu"
	grep -q bashclub-memtest "$menu" || { echo "zpowermenu nicht angepasst"; exit 1; }

	# Hooks (hooks/): Farbschema für das Textmenü; Probe-Boot mit Rückfall
	# (bashclub-be reboot) mit den Werkzeugen dafür im Image
	for stage in early-setup.d boot-sel.d; do
		mkdir -p /etc/zfsbootmenu/hooks/$stage
		install -m 0755 /src/hooks/$stage/* /etc/zfsbootmenu/hooks/$stage/
	done
	echo "install_items+=\" /usr/bin/wdctl /usr/bin/umount /usr/bin/mv /usr/bin/sync /usr/bin/udevadm \"" >>/etc/zfsbootmenu/dracut.conf.d/bashclub.conf

	# Ohne BootMountPoint hängt generate-zbm nichts ein, schreibt direkt nach ImageDir
	mkdir -p /esp/EFI/zbm
	cat >/etc/zfsbootmenu/config.yaml <<C
Global:
  ManageImages: true
  DracutConfDir: /etc/zfsbootmenu/dracut.conf.d
Components:
  ImageDir: /esp/EFI/zbm
  Versions: false
  Enabled: true
EFI:
  ImageDir: /esp/EFI/zbm
  Versions: false
  Enabled: true
  SplashImage: /etc/zfsbootmenu/splash.bmp
Kernel:
  CommandLine: quiet loglevel=0 zbm.timeout=3 watchdog.stop_on_reboot=0
C
	generate-zbm --kernel "/boot/vmlinuz-$ABI" --kver "$ABI" >/build/generate.log 2>&1 || { tail -30 /build/generate.log; exit 1; }
	ls -l /esp/EFI/zbm

	# Signieren für shim (MOK): derselbe Schlüssel wie für die Module
	openssl x509 -inform DER -in /keys/signing_key.x509 -out /build/cert.pem
	sbsign --key /keys/signing_key.pem --cert /build/cert.pem \
		--output /out/zfsbootmenu.EFI /esp/EFI/zbm/vmlinuz.EFI >/dev/null
	sbverify --cert /build/cert.pem /out/zfsbootmenu.EFI
	# Speichertest: Debians memtest86+ mit demselben Schlüssel, startet über shim
	sbsign --key /keys/signing_key.pem --cert /build/cert.pem \
		--output /out/memtest86+x64.efi /boot/memtest86+x64.efi >/dev/null
	sbverify --cert /build/cert.pem /out/memtest86+x64.efi
	cp /boot/memtest86+x64.bin /out/
	objdump -h /out/zfsbootmenu.EFI | grep -q "\.splash" || { echo "Startbild fehlt im Image"; exit 1; }
	# Probe-Boot: Hooks und Werkzeuge im initramfs, Watchdog übersteht kexec
	objcopy -O binary --only-section=.initrd /out/zfsbootmenu.EFI /build/initrd.img
	for f in hooks/early-setup.d/20-bashclub-probe hooks/boot-sel.d/20-bashclub-probe usr/bin/wdctl usr/bin/udevadm; do
		lsinitrd /build/initrd.img | grep -q "$f\$" || { echo "$f fehlt im Image"; exit 1; }
	done
	objcopy -O binary --only-section=.cmdline /out/zfsbootmenu.EFI /build/cmdline
	grep -q watchdog.stop_on_reboot=0 /build/cmdline || { echo "Kernel-Zeile ohne watchdog.stop_on_reboot=0"; exit 1; }
	cp /esp/EFI/zbm/vmlinuz-bootmenu /esp/EFI/zbm/initramfs-bootmenu.img /out/
	# Versionen für das Paket (package.sh)
	printf "ZBM_VERSION=%s\nZFS_VERSION=%s\n" "$VERSION" "$(dpkg-query -W -f "\${Version}" openzfs-zfsutils | cut -d- -f1)" >/out/VERSION
	# Für Quellcode und Lizenzen (package.sh, CI): alle Pakete des Build-
	# Containers (Obermenge dessen, was ins Image kommt), Lizenz von ZFSBootMenu
	dpkg-query -W -f "\${Package} \${Version}\n" | sort >/out/PACKAGES
	cp "/build/zfsbootmenu-$VERSION/LICENSE" /out/LICENSE.zfsbootmenu
	cp "/build/zfsbootmenu-$VERSION/LICENSE.fonts" /out/LICENSE.zfsbootmenu-fonts
	cd /out && sha256sum zfsbootmenu.EFI vmlinuz-bootmenu initramfs-bootmenu.img memtest86+x64.efi memtest86+x64.bin >SHA256SUMS
	zfs version | head -1
'
ls -l "$out"
