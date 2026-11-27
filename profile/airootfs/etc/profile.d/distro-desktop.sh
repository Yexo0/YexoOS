# shellcheck shell=sh
# /etc/profile.d/distro-desktop.sh — variables de la session graphique
# Applications Qt (Wireshark) aux couleurs du thème GTK sombre
export QT_QPA_PLATFORMTHEME=gtk3
# Pas de bus d'accessibilité (at-spi) : démarrage des applications GTK plus rapide
export NO_AT_BRIDGE=1
export GTK_A11Y=none
