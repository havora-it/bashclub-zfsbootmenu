# shellcheck shell=bash
# Boot-Pool per GUID auch für das gestartete System (bashclub-zfsbootmenu),
# angehängt an zfsbootmenu-core.sh (build.sh); kexec_kernel ruft es für den
# Pool-Teil von root= auf (zbm/bashclub-rootguid.sed).
#
# ZFSBootMenu übergibt root=zfs:<pool>/<be>. Das initramfs des Systems
# importiert den Pool dann nach Namen, und wenn das scheitert (zwei Pools
# „rpool“: „more than one matching pool“), aus seiner zpool.cache. Hat man im
# Menü eine Kopie gestartet (z. B. eine Sicherung per zfs send, gleicher Name),
# während das Original steckt, käme der Kernel aus der Kopie, Root aber aus
# dem Original. Mit root=zfs:<guid>/<be> importiert das initramfs genau den
# Pool, aus dem ZFSBootMenu den Kernel geladen hat.
#
# Nur wenn das System es versteht: Präfix root=zfs: bzw. root=ZFS= und das
# zfs-Skript von initramfs-tools im BE löst eine GUID auf (OpenZFS
# contrib/initramfs/scripts/zfs: „In case the pool was specified as guid“).
# Sonst (dracut, andere Präfixe, ältere Skripte) bleibt der Name.
# arg1: BE (pool/ROOT/be), arg2: eingehängtes BE, arg3: Präfix von root=
# prints: BE mit GUID statt Poolname, oder unverändert
bashclub_root_fs() {
  local fs="${1}" mnt="${2}" prefix="${3}" pool guid script
  pool="${fs%%/*}"
  script="${mnt}/usr/share/initramfs-tools/scripts/zfs"
  case "${prefix}" in
    root=zfs:|root=ZFS=) ;;
    *) echo "${fs}"; return 0 ;;
  esac
  if [ -n "${mnt}" ] && [ -r "${script}" ] && grep -q 'pool was specified as guid' "${script}" \
    && guid="$( zpool get -H -o value guid "${pool}" 2>/dev/null )" && [[ ${guid} =~ ^[0-9]+$ ]]; then
    zinfo "bashclub: root= mit Pool-GUID ${guid} statt ${pool}"
    echo "${guid}${fs#"${pool}"}"
  else
    echo "${fs}"
  fi
}
