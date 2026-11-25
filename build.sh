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
# BRAND: Marke (Paketname, Startbild, Farben des Textmenüs), Standard
# branding/bashclub.env; eine andere Marke bringt eine Datei dieser Form mit
# Ergebnis: zfsbootmenu.EFI (signiert, für shim als grubx64.efi, mit dem
# Startbild der Marke), vmlinuz-bootmenu und initramfs-bootmenu.img
# (BIOS über syslinux), memtest86+x64.efi (signiert, eigener Booteintrag über
# shim) und memtest86+x64.bin (BIOS), SHA256SUMS, VERSION und BRAND (für package.sh). Die Prüfsumme des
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

# Marke einlesen und prüfen; der Container bekommt sie geprüft in /brand
# (BRAND mit den Werten, splash.svg, copyright)
brand=${BRAND:-$here/branding/bashclub.env}
brand_dir=$(cd "$(dirname "$brand")" && pwd)
ZBM_COPYRIGHT=""
# shellcheck disable=SC1090 # Datei der Marke, Shell-Syntax
. "$brand_dir/$(basename "$brand")"
fail() { echo "build.sh: Marke $brand: $*" >&2; exit 1; }
case ${ZBM_PACKAGE:-} in
"" | *[!a-z0-9.+-]* | [!a-z0-9]*) fail "ZBM_PACKAGE fehlt oder ist kein Paketname" ;;
esac
[ -n "${ZBM_BRAND:-}" ] && [ -n "${ZBM_MAINTAINER:-}" ] && [ -n "${ZBM_SOURCES:-}" ] || fail "ZBM_BRAND, ZBM_MAINTAINER und ZBM_SOURCES nötig"
case ${ZBM_SPLASH_WIDTH:-} in "" | *[!0-9]*) fail "ZBM_SPLASH_WIDTH ist keine Zahl" ;; esac
case ${ZBM_SPLASH_CANVAS:-} in "" | [0-9]*x[0-9]*) ;; *) fail "ZBM_SPLASH_CANVAS ist nicht <breite>x<höhe>" ;; esac
case ${ZBM_SPLASH_CANVAS:-} in *x*[!0-9]* | *[!0-9]*x*) fail "ZBM_SPLASH_CANVAS ist nicht <breite>x<höhe>" ;; esac
case ${ZBM_SPLASH_HINT:-} in *[\<\>\&\"]*) fail "ZBM_SPLASH_HINT ohne < > & \"" ;; esac
[ -f "$brand_dir/${ZBM_SPLASH:-}" ] || fail "Startbild ZBM_SPLASH=${ZBM_SPLASH:-} fehlt"
# shellcheck disable=SC2086 # Liste
set -- $ZBM_PALETTE
[ $# = 16 ] || fail "ZBM_PALETTE braucht 16 Farben, hat $#"
for color; do
	case $color in [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;; *) fail "Farbe $color ist nicht rrggbb" ;; esac
done
[ -z "$ZBM_COPYRIGHT" ] || [ -f "$brand_dir/$ZBM_COPYRIGHT" ] || fail "ZBM_COPYRIGHT=$ZBM_COPYRIGHT fehlt"
brand_tmp=$(mktemp -d)
trap 'rm -r "${brand_tmp:?}"' EXIT
q() { printf "%s='%s'\n" "$1" "$(printf %s "$2" | sed "s/'/'\\\\''/g")"; }
{
	q ZBM_PACKAGE "$ZBM_PACKAGE"
	q ZBM_BRAND "$ZBM_BRAND"
	q ZBM_MAINTAINER "$ZBM_MAINTAINER"
	q ZBM_SOURCES "$ZBM_SOURCES"
	q ZBM_SPLASH_WIDTH "$ZBM_SPLASH_WIDTH"
	q ZBM_SPLASH_BACKGROUND "${ZBM_SPLASH_BACKGROUND:-black}"
	q ZBM_SPLASH_CANVAS "${ZBM_SPLASH_CANVAS:-}"
	q ZBM_SPLASH_HINT "${ZBM_SPLASH_HINT:-}"
	q ZBM_SPLASH_HINT_COLOR "${ZBM_SPLASH_HINT_COLOR:-#b8bbc0}"
	q ZBM_PALETTE "$*"
} >"$brand_tmp/BRAND"
cp "$brand_dir/$ZBM_SPLASH" "$brand_tmp/splash.svg"
if [ -n "$ZBM_COPYRIGHT" ]; then cp "$brand_dir/$ZBM_COPYRIGHT" "$brand_tmp/copyright"; else : >"$brand_tmp/copyright"; fi
chmod -R a+rX "$brand_tmp"

# APT_PROXY (z. B. http://10.91.0.20:3142): Paket-Cache für apt im Container
podman run --rm -v "$here:/src:ro" -v "$brand_tmp:/brand:ro" -v "$debs:/debs:ro" -v "$keys:/keys:ro" -v "$out:/out" -e http_proxy="${APT_PROXY:-}" \
	-e VERSION="$version" -e ABI="$abi" "docker.io/library/debian:$suite" sh -euc '
	export DEBIAN_FRONTEND=noninteractive
	apt="apt-get -qq -y --no-install-recommends"
	apt-get update -qq
	$apt install ca-certificates curl make sbsigntool openssl \
		libsort-versions-perl libboolean-perl libyaml-pp-perl fzf mbuffer kexec-tools \
		dracut-core systemd-boot-efi bsdextrautils kbd procps kmod binutils librsvg2-bin netpbm fonts-dejavu-core memtest86+ efibootmgr zstd gcc libc6-dev >/dev/null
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

	# Startbild der Marke (der Stub zeichnet es mittig vor ZBM)
	. /brand/BRAND
	# ZBM_SPLASH_CANVAS (z. B. 1024x768): Logo mittig auf einer Fläche in der
	# Hintergrundfarbe, etwa wie ein Plymouth-Theme danach; außerhalb füllt
	# der Stub schwarz
	pad=cat
	if [ -n "$ZBM_SPLASH_CANVAS" ]; then
		pad="pnmpad -width=${ZBM_SPLASH_CANVAS%x*} -height=${ZBM_SPLASH_CANVAS#*x} -halign=0.5 -valign=0.5 -color=$ZBM_SPLASH_BACKGROUND"
	fi
	rsvg-convert -w "$ZBM_SPLASH_WIDTH" --background-color="$ZBM_SPLASH_BACKGROUND" /brand/splash.svg \
		| pngtopnm -mix -background "$ZBM_SPLASH_BACKGROUND" >/build/logo.ppm
	# ZBM_SPLASH_HINT: Zeile unter dem Logo (z. B. die Taste fürs Menü), oben
	# gleich viel Abstand, damit das Logo in der Mitte bleibt
	if [ -n "$ZBM_SPLASH_HINT" ]; then
		w=$ZBM_SPLASH_WIDTH
		printf "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%s\" height=\"48\"><text x=\"%s\" y=\"34\" text-anchor=\"middle\" font-family=\"DejaVu Sans\" font-size=\"15\" fill=\"%s\">%s</text></svg>" \
			"$w" "$((w / 2))" "$ZBM_SPLASH_HINT_COLOR" "$ZBM_SPLASH_HINT" >/build/hint.svg
		rsvg-convert --background-color="$ZBM_SPLASH_BACKGROUND" /build/hint.svg | pngtopnm -mix -background "$ZBM_SPLASH_BACKGROUND" >/build/hint.ppm
		ppmmake "$ZBM_SPLASH_BACKGROUND" "$w" 48 >/build/space.ppm
		pamcat -tb /build/space.ppm /build/logo.ppm /build/hint.ppm >/build/splash.ppm
	else
		cp /build/logo.ppm /build/splash.ppm
	fi
	$pad </build/splash.ppm >/build/splash-full.ppm
	ppmtobmp -bpp 24 </build/splash-full.ppm >/etc/zfsbootmenu/splash.bmp
	# Rand um das Startbild (ruhiger Start, init.d/14-bashclub-splash): Farbe
	# und Größe des Bilds; bashclub-fbfill füllt außerhalb in dieser Farbe
	mkdir -p /usr/share/bashclub-zfsbootmenu
	bg=$(ppmmake "$ZBM_SPLASH_BACKGROUND" 1 1 | tail -c 3 | od -An -tx1 | tr -d " \n")
	size=$(head -n 2 /build/splash-full.ppm | tail -n 1 | tr " " x)
	echo "$bg $size" >/usr/share/bashclub-zfsbootmenu/splash
	gcc -Os -s -Wall -Wextra -Werror -static -o /usr/bin/bashclub-fbfill /src/zbm/bashclub-fbfill.c

	# Speichertest im Power-Menü (Strg+X): BootNext auf den UEFI-Eintrag
	# „bashclub memtest“; Skript und efibootmgr ins Image
	install -D -m 0755 /src/zbm/bashclub-memtest /libexec/bashclub-memtest
	mkdir -p /etc/zfsbootmenu/dracut.conf.d
	echo "install_items+=\" /libexec/bashclub-memtest /usr/bin/efibootmgr \"" >/etc/zfsbootmenu/dracut.conf.d/bashclub.conf
	menu=/usr/share/zfsbootmenu/libexec/zpowermenu
	sed -i "/^if execute=/i if [ -x /libexec/bashclub-memtest ] \&\& /libexec/bashclub-memtest --check; then\n    PROMPT+=(\"/libexec/bashclub-memtest:Speichertest / Memory test (memtest86+)\")\nfi\n" "$menu"
	grep -q bashclub-memtest "$menu" || { echo "zpowermenu nicht angepasst"; exit 1; }

	# Ruhiger Start (zbm/bashclub-quiet.sh): Unter UEFI läuft ZBM auf tty2
	# (Kernel-Zeile unten), tty1 behält das Startbild des Stubs. Statt des
	# Countdowns wartet ZBM unsichtbar auf Esc; sichtbar wird es für das Menü,
	# Meldungen, Passphrasen, die Notfall-Shell und Hinweise.
	lib=/usr/share/zfsbootmenu/lib/zfsbootmenu-core.sh
	init=/usr/share/zfsbootmenu/libexec/zfsbootmenu-init
	cat /src/zbm/bashclub-quiet.sh >>"$lib"
	sed -i -e "/^timed_prompt() {\$/a\\  bashclub_unquiet" -e "/^emergency_shell() {\$/a\\  bashclub_unquiet" \
		-e "s/^\(\s*\)zfs load-key -L prompt /\1bashclub_unquiet; zfs load-key -L prompt /" "$lib"
	sed -i "s/^  if timed_prompt -d \"\\\${menu_timeout}\" \\\\\$/  if bashclub_countdown -d \"\\\${menu_timeout}\" \\\\/" "$init"
	[ "$(grep -c "^  bashclub_unquiet\$" "$lib")" = 2 ] && [ "$(grep -c "bashclub_unquiet; zfs load-key -L prompt" "$lib")" = 2 ] \
		&& grep -q "^  if bashclub_countdown -d" "$init" || { echo "Ruhiger Start: ZBM nicht angepasst"; exit 1; }
	install -m 0755 /src/zbm/14-bashclub-splash /src/zbm/15-bashclub-keys /usr/share/zfsbootmenu/init.d/
	# Pool-Teil von root= per GUID (zbm/bashclub-rootguid.sh): das gestartete
	# System importiert genau den Pool, aus dem ZBM den Kernel geladen hat
	cat /src/zbm/bashclub-rootguid.sh >>"$lib"
	sed -i -f /src/zbm/bashclub-rootguid.sed "$lib"
	[ "$(grep -c "^    --command-line=\"\${root_prefix}\$( bashclub_root_fs " "$lib")" = 1 ] || { echo "root= per GUID: ZBM nicht angepasst"; exit 1; }
	# Hostid des Images (vom Build-Container) verwerfen, siehe zbm/19-bashclub-hostid
	install -m 0755 /src/zbm/19-bashclub-hostid /usr/share/zfsbootmenu/init.d/
	echo "install_items+=\" /usr/bin/chvt /usr/bin/stty /usr/bin/bashclub-fbfill /usr/share/bashclub-zfsbootmenu/splash \"" >>/etc/zfsbootmenu/dracut.conf.d/bashclub.conf

	# Hooks (hooks/): Farbschema für das Textmenü; Probe-Boot mit Rückfall
	# (bashclub-be reboot) mit den Werkzeugen dafür im Image; Boot-Pool per
	# GUID statt per Name
	for stage in early-setup.d boot-sel.d; do
		mkdir -p /etc/zfsbootmenu/hooks/$stage
		install -m 0755 /src/hooks/$stage/* /etc/zfsbootmenu/hooks/$stage/
	done
	# Farben der Marke ins Textmenü
	colors=/etc/zfsbootmenu/hooks/early-setup.d/10-bashclub-colors
	sed -i "s/^PALETTE=.*/PALETTE=\"$ZBM_PALETTE\"/" "$colors"
	grep -qx "PALETTE=\"$ZBM_PALETTE\"" "$colors" || { echo "Farben nicht gesetzt"; exit 1; }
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
  CommandLine: quiet loglevel=0 console=tty2 fbcon=vc:2-63 zbm.timeout=3 watchdog.stop_on_reboot=0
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
	# Boot-Pool per GUID (hooks/early-setup.d/40-bashclub-bootpool) mit zdb, lsblk, od
	for f in hooks/early-setup.d/50-bashclub-probe hooks/boot-sel.d/20-bashclub-probe hooks/early-setup.d/40-bashclub-bootpool \
		usr/bin/wdctl usr/bin/udevadm bin/zdb bin/lsblk bin/od; do
		lsinitrd /build/initrd.img | grep -q "$f\$" || { echo "$f fehlt im Image"; exit 1; }
	done
	objcopy -O binary --only-section=.cmdline /out/zfsbootmenu.EFI /build/cmdline
	grep -q watchdog.stop_on_reboot=0 /build/cmdline || { echo "Kernel-Zeile ohne watchdog.stop_on_reboot=0"; exit 1; }
	for arg in quiet console=tty2 fbcon=vc:2-63; do
		grep -qw -- "$arg" /build/cmdline || { echo "Kernel-Zeile ohne $arg"; exit 1; }
	done
	for f in usr/bin/chvt usr/bin/bashclub-fbfill usr/share/bashclub-zfsbootmenu/splash libexec/init.d/14-bashclub-splash libexec/init.d/15-bashclub-keys libexec/init.d/19-bashclub-hostid; do
		lsinitrd /build/initrd.img | grep -q "$f\$" || { echo "$f fehlt im Image"; exit 1; }
	done
	lsinitrd -f usr/lib/zfsbootmenu-core.sh /build/initrd.img | grep -q "^bashclub_countdown()" || { echo "Ruhiger Start fehlt im Image"; exit 1; }
	lsinitrd -f usr/lib/zfsbootmenu-core.sh /build/initrd.img | grep -q "^bashclub_root_fs()" || { echo "root= per GUID fehlt im Image"; exit 1; }
	cp /esp/EFI/zbm/vmlinuz-bootmenu /esp/EFI/zbm/initramfs-bootmenu.img /out/
	# Versionen für das Paket (package.sh)
	printf "ZBM_VERSION=%s\nZFS_VERSION=%s\n" "$VERSION" "$(dpkg-query -W -f "\${Version}" openzfs-zfsutils | cut -d- -f1)" >/out/VERSION
	# Marke für das Paket (package.sh): Name, Beschreibung, copyright
	cp /brand/BRAND /out/BRAND
	cp /brand/copyright /out/COPYRIGHT.brand
	# Für Quellcode und Lizenzen (package.sh, CI): alle Pakete des Build-
	# Containers (Obermenge dessen, was ins Image kommt), Lizenz von ZFSBootMenu
	dpkg-query -W -f "\${Package} \${Version}\n" | sort >/out/PACKAGES
	cp "/build/zfsbootmenu-$VERSION/LICENSE" /out/LICENSE.zfsbootmenu
	cp "/build/zfsbootmenu-$VERSION/LICENSE.fonts" /out/LICENSE.zfsbootmenu-fonts
	cd /out && sha256sum zfsbootmenu.EFI vmlinuz-bootmenu initramfs-bootmenu.img memtest86+x64.efi memtest86+x64.bin >SHA256SUMS
	zfs version | head -1
'
ls -l "$out"
