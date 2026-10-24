# bashclub-zfsbootmenu

Signiertes ZFSBootMenu-Image für „Debian bashclub Edition“ (`bashclub-debian`), gebaut aus dem Debian-Kernel und den OpenZFS-Paketen von `bashclub-zfs-kernel`.

## Warum ein eigenes Image

- **Secure Boot:** ZFSBootMenu liefert keine signierten Images. Die Kette ist Firmware (Microsoft-CA) → shim (Debian) → **ZBM-Image (MOK)** → kexec → Debian-Kernel (Debian-signiert) → **ZFS-Modul (MOK)**. Image und Module tragen denselben bashclub-Schlüssel; der Server braucht keinen privaten Schlüssel.
- **Unabhängig vom installierten System:** ZBM bringt Kernel und ZFS mit. Ein kaputtes Modul im System macht den Server nicht unbootbar, ein älteres Boot Environment bleibt wählbar.
- **Gleicher ZFS-Stand wie das System:** Das Image enthält dieselbe OpenZFS-Version wie `bashclub-zfs-kernel`, Pool-Features passen also immer.

## Bauen

```
build.sh <suite> <zbm-version> <kernel-abi> <deb-verzeichnis> <schlüssel> <ausgabe>
build.sh trixie 3.1.0 6.12.113+deb13-amd64 /root/out /root/keys /root/zbm-out
```

Läuft vollständig in einem Container `debian:<suite>`. Neue Debian-Versionen wie forky brauchen nur eine andere Suite und Pakete daraus. Ablauf:

1. Debian-Kernel und die OpenZFS-Pakete aus `<deb-verzeichnis>` installieren, einschließlich `openzfs-zfs-dracut`.
2. ZFSBootMenu aus dem Quelltext (`make core dracut`), Tarball geprüft gegen `versions/zfsbootmenu-<version>.sha256`.
3. `generate-zbm` erzeugt das EFI-Image (systemd-boot-Stub, mit dem bashclub-Logo aus `branding/` als Startbild `SplashImage`) sowie Kernel und initramfs für den BIOS-Weg.
4. `sbsign` mit dem MOK-Schlüssel, `sbverify` prüft. Ebenso für Debians memtest86+: Der Installer legt es als eigenen UEFI-Booteintrag hinter shim ab, damit der Speichertest auch mit Secure Boot startet.

Ergebnis: `zfsbootmenu.EFI` (signiert, für shim als `grubx64.efi`), `vmlinuz-bootmenu`, `initramfs-bootmenu.img`, `memtest86+x64.efi` (signiert), `memtest86+x64.bin` (BIOS), `SHA256SUMS`.

Im ZBM-Menü öffnet **Strg+X** das Power-Menü: „Reboot to UEFI Firmware“ und „Speichertest / Memory test (memtest86+)“ (setzt den UEFI-Eintrag „bashclub memtest“ als nächsten Start; nur unter UEFI). In der Recovery-Shell gibt es `firmware-setup`. Das Textmenü nutzt das bashclub-Farbschema (Konsolenpalette per early-setup-Hook), der Countdown ist 3 s.

**Stand 2026-10-23:** ZBM 3.1.0 mit OpenZFS 2.4.4 und Kernel 6.12.113+deb13 gebaut und signiert (`sbverify`: OK). Der Boot unter Secure Boot wird mit dem Installer aus `bashclub-debian` geprüft.

## Offen

- Debian-Paket `bashclub-zfsbootmenu`: Image ausrollen, alle ESPs synchron halten, vorheriges Image als Rückfall-Booteintrag behalten, shim und Booteinträge einrichten, syslinux für BIOS.
- Hooks für den Probe-Boot (aus Spike B von Freehold Office), Watchdog.
- CI: Neubau bei jedem ZBM-, OpenZFS- und Kernel-Release; arm64.

## Lizenz

Eigene Skripte: GPL-3.0-or-later (`LICENSE`). ZFSBootMenu: MIT. OpenZFS: CDDL-1.0.
