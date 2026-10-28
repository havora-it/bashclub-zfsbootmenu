# shellcheck shell=bash disable=SC2154 # control_term, menu_timeout: /etc/zfsbootmenu.conf
# Ruhiger Start (bashclub-zfsbootmenu), angehängt an zfsbootmenu-core.sh
# (build.sh): Funktionen für jeden Teil von ZFSBootMenu.
#
# Unter UEFI läuft ZFSBootMenu auf tty2 (Kernel-Zeile des Images:
# console=tty2 fbcon=vc:2-63). tty1 bleibt ohne Framebuffer-Konsole und ist
# die sichtbare Konsole: Dort steht das Startbild des Stubs, bis das System
# per kexec startet und Plymouth übernimmt. Alles, was ZFSBootMenu ausgibt,
# landet ungesehen auf tty2. Sichtbar wird es, sobald ZFSBootMenu etwas
# braucht oder zeigen muss (bashclub_unquiet: Wechsel auf tty2): Esc in der
# Wartezeit, Meldungen (timed_prompt), Passphrase, Notfall-Shell, Hinweise
# aus /run/bashclub-notice (z. B. Rückfall des Probe-Boots). Alt+F2 zeigt
# ZFSBootMenu jederzeit von Hand.
# Unter BIOS (syslinux, eigene Kernel-Zeile ohne console=tty2) ist tty1 die
# Konsole von ZFSBootMenu: alles wie bei ZFSBootMenu üblich, mit Countdown.

# Läuft ZFSBootMenu auf einer anderen als der sichtbaren Konsole?
bashclub_quiet() {
  local active
  [[ ${control_term} =~ ^/dev/tty[0-9]+$ ]] || return 1
  read -r active </sys/class/tty/tty0/active 2>/dev/null || return 1
  [ "/dev/${active}" != "${control_term}" ]
}

# ZFSBootMenu sichtbar machen (Wechsel auf seine Konsole); sonst nichts
bashclub_unquiet() {
  bashclub_quiet || return 0
  chvt "${control_term#/dev/tty}" 2>/dev/null
  zinfo "bashclub: ZFSBootMenu sichtbar (${control_term})"
  return 0
}

# Ersatz für den Countdown von zfsbootmenu-init, gleiche Argumente und
# Rückgabe wie timed_prompt (0: starten, 1: Menü)
bashclub_countdown() {
  local line key fd active end
  local notice=()

  # Hinweise immer sichtbar, länger als die gewöhnliche Wartezeit: 9 s, denn
  # die Zeile „Booting … in N seconds“ hat so viele Stellen wie zbm.timeout
  # (einstellig); bei 10 blieb beim Wechsel auf 9 ein Zeichen stehen
  if [ -s /run/bashclub-notice ]; then
    while IFS= read -r line; do
      notice+=( -m "$( colorize red "${line}" )" )
    done </run/bashclub-notice
    rm -f /run/bashclub-notice
    bashclub_unquiet
    timed_prompt "${notice[@]}" -m "" "$@" -d 9
    return
  fi

  bashclub_quiet || { timed_prompt "$@"; return; }

  # Ruhig: auf der sichtbaren Konsole auf Esc (Menü) oder Enter (sofort
  # starten) warten, ohne etwas zu zeichnen; das Startbild bleibt stehen
  # Deskriptor aus init.d/15-bashclub-keys (früh geöffnet, Tasten seitdem
  # liegen dort), sonst jetzt öffnen
  if [ -n "${BASHCLUB_KEYS}" ] && [ -e "/proc/self/fd/${BASHCLUB_KEYS}" ]; then
    fd="${BASHCLUB_KEYS}"
  else
    read -r active </sys/class/tty/tty0/active
    exec {fd}<"/dev/${active}" || { bashclub_unquiet; timed_prompt "$@"; return; }
  fi
  end=$(( SECONDS + menu_timeout ))
  while [ "${SECONDS}" -lt "${end}" ]; do
    IFS='' read -r -s -N 1 -t 1 -u "${fd}" key || continue
    case "${key}" in
      $'\e')
        exec {fd}<&-
        zinfo "bashclub: Esc in der Wartezeit, Menü"
        bashclub_unquiet
        return 1
        ;;
      $'\n'|$'\r')
        break
        ;;
    esac
  done
  exec {fd}<&-
  return 0
}
