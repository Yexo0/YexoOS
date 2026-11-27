#!/usr/bin/env bash
# shellcheck disable=SC2034
# profiledef.sh — définition du profil archiso (variables @…@ remplies par build.sh)

iso_name="@DISTRO_ID@"
iso_label="@DISTRO_LABEL@_$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m)"
iso_publisher="@DISTRO_AUTHOR@ <@DISTRO_URL@>"
iso_application="@DISTRO_NAME@ Live USB"
iso_version="$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y.%m.%d)"
install_dir="arch"
# UEFI via GRUB (au lieu de systemd-boot) : menu thémable, identique au BIOS
bootmodes=('bios.syslinux'
           'uefi.grub')
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
# squashfs en zstd niveau 19, blocs de 256 Kio : lecture 4 fois plus rapide que
# xz (lancement des applications, démarrage) pour ~8 % de taille en plus
# (mesures dans le README, section « Performances »)
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '19' '-b' '256K')
bootstrap_tarball_compression=('zstd' '-c' '-T0' '--auto-threads=logical' '--long' '-19')
kernel_params_aarch64="clk_ignore_unused pd_ignore_unused arm64.nopauth"
# cow_spacesize : espace d'écriture de la session live (RAM, utilisé à la
# demande), 1 Gio au lieu des 256 Mio par défaut d'archiso.
# zswap.enabled=0 : le swap compressé est géré par zram (zram-generator).
kernel_params_x86_64="cow_spacesize=1G zswap.enabled=0"
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/root"]="0:0:750"
  ["/root/.gnupg"]="0:0:700"
  ["/etc/sudoers.d"]="0:0:750"
  ["/etc/sudoers.d/10-wheel"]="0:0:440"
  ["/etc/polkit-1/rules.d"]="0:0:755"
  ["/usr/local/lib/distro/live-user-setup"]="0:0:755"
  ["/usr/local/lib/distro/branding-hook"]="0:0:755"
  ["/usr/local/lib/distro/session-setup"]="0:0:755"
  ["/usr/local/bin/@TOOLBOX_CMD@"]="0:0:755"
)
