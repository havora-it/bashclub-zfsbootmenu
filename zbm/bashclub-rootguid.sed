# kexec_kernel (zfsbootmenu-core.sh): Pool-Teil von root= per GUID
# (zbm/bashclub-rootguid.sh); build.sh prüft, dass genau diese Zeile passt
s|^\(    --command-line="${root_prefix}\)${fs}\( ${cli_args}" 2>&1 )"\)$|\1$( bashclub_root_fs "${fs}" "${mnt}" "${root_prefix}" )\2|
