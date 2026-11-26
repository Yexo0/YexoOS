# shellcheck shell=bash
# shellcheck disable=SC2034 # TB_MODULE est lu par log() (common.sh)
# toolbox/lib/tools.sh — 5. Récupération (PhotoRec/TestDisk), 7. Clonage
# (Clonezilla), 9. Test RAM / stress, 10. Bureau à distance (Remmina).

# --- 5. Récupération de fichiers -------------------------------------------------
module_recovery() {
    TB_MODULE="recuperation"
    local choice disk dest
    choice="$(ui_menu "Récupération de fichiers" "Outil :" \
        photorec "PhotoRec : récupérer des fichiers supprimés (photos, documents…)" \
        testdisk "TestDisk : retrouver une partition perdue, réparer un secteur de boot")" || return 0
    case "${choice}" in
        photorec)
            ui_msg "PhotoRec" "PhotoRec lit le disque secteur par secteur et recopie les fichiers retrouvés.\n\nRègle d'or : ne JAMAIS enregistrer les fichiers récupérés sur le disque analysé (on écraserait ce qu'on cherche). La destination doit être un autre disque.\n\nLes noms de fichiers d'origine sont perdus : les fichiers sont triés par type dans des dossiers recup_dir.N."
            disk="$(choose_disk "PhotoRec : disque à analyser")" || return 0
            dest="$(choose_destination "PhotoRec : destination" "${disk}")" || return 0
            dest="${dest}/${DISTRO_ID}-photorec-$(date +%Y%m%d-%H%M)"
            mkdir -p -- "${dest}"
            log "photorec ${disk} -> ${dest}"
            (cd /tmp && run_fullscreen photorec /log /d "${dest}/recup_dir" "${disk}")
            sync
            ui_msg "PhotoRec" "Fichiers récupérés dans :\n${dest}"
            [[ "${dest}" != /tmp/* ]] && unmount_path "$(findmnt -nro TARGET -T "${dest}")"
            ;;
        testdisk)
            disk="$(choose_disk "TestDisk : disque à analyser")" || return 0
            ui_yesno "TestDisk" "Disque : ${disk} ($(disk_desc "${disk}"))\n\nL'analyse est sans risque. TestDisk n'écrit sur le disque que si vous choisissez « Write » dans son menu et le confirmez.\n\nLancer TestDisk ?" --defaultno || return 0
            log "testdisk ${disk} ($(disk_desc "${disk}"))"
            (cd /tmp && run_fullscreen testdisk /log "${disk}")
            ;;
    esac
}

# --- 7. Clonage de disque -------------------------------------------------------
module_clone() {
    TB_MODULE="clonage"
    local list="" d
    while read -r d; do list+="  ${d}  $(disk_desc "$d")\n"; done < <(list_disks)
    ui_yesno "Clonage (Clonezilla)" "Clonezilla copie un disque ou une partition vers un autre disque, ou vers une image (sur un disque externe ou un partage réseau).\n\nDisques détectés :\n${list}\nATTENTION : le disque cible est entièrement écrasé. Clonezilla demande lui-même une double confirmation en affichant le disque cible : vérifier le modèle et la taille.\n\nLancer Clonezilla ?" --defaultno || return 0
    log "lancement de clonezilla"
    run_fullscreen clonezilla
}

# --- 9. Test RAM / stress ---------------------------------------------------------
module_ram() {
    TB_MODULE="ram"
    local choice avail mb secs
    choice="$(ui_menu "Test RAM / stress" "Test :" \
        memtester "Test rapide de la RAM libre (memtester, quelques minutes)" \
        stress "Test de charge CPU + températures (stress-ng)" \
        memtest "Test complet de la RAM au démarrage (Memtest86+)")" || return 0
    case "${choice}" in
        memtester)
            avail=$(( $(awk '/^MemAvailable/ { print $2 }' /proc/meminfo) / 1024 ))
            mb=$(( avail - 400 ))
            ((mb > 64)) || { ui_msg "memtester" "Pas assez de RAM libre (${avail} Mo)."; return 0; }
            mb="$(ui_input "memtester" "Quantité de RAM à tester en Mo (${avail} Mo disponibles ; le système en garde 400) :" "${mb}")" || return 0
            if [[ ! "${mb}" =~ ^[0-9]+$ ]] || ((mb == 0 || mb > avail)); then
                ui_msg "memtester" "Valeur invalide."
                return 0
            fi
            ui_live "memtester ${mb} Mo (1 passe)" memtester "${mb}M" 1
            local rc=$?
            if ((rc == 0)); then
                ui_msg "memtester" "Aucune erreur sur ${mb} Mo.\n\nmemtester ne teste que la RAM libre : pour un test complet, utiliser Memtest86+ au démarrage."
            else
                ui_msg "memtester" "ERREURS détectées (code ${rc}) : barrette probablement défectueuse.\nConfirmer avec Memtest86+ au démarrage, puis tester les barrettes une par une."
            fi
            log "memtester ${mb} Mo : code ${rc}" ;;
        stress)
            secs="$(ui_input "stress-ng" "Durée du test de charge en secondes :" "60")" || return 0
            if [[ ! "${secs}" =~ ^[0-9]+$ ]] || ((secs == 0 || secs > 3600)); then
                ui_msg "stress-ng" "Valeur invalide."
                return 0
            fi
            ui_live "Charge CPU ${secs} s — températures avant/après" bash -c \
                "echo '== Avant =='; sensors 2>/dev/null | grep -E '°C' | head -n 12
                 echo; echo '== Charge ${secs} s sur tous les cœurs ==';
                 stress-ng --cpu 0 --vm 1 --vm-bytes 25% --timeout ${secs}s --metrics-brief 2>&1
                 echo; echo '== Après =='; sensors 2>/dev/null | grep -E '°C' | head -n 12" ;;
        memtest)
            if ui_yesno "Memtest86+" "Memtest86+ teste toute la RAM, hors système : il se lance depuis le menu de démarrage de la clé.\n\n1. Redémarrer sur la clé ${DISTRO_NAME}\n2. Choisir « Test de la mémoire RAM (Memtest86+) »\n3. Laisser tourner au moins une passe complète (Pass 100 %)\n4. Toute ligne rouge = barrette défectueuse\n\nRedémarrer maintenant ?" --defaultno; then
                log "redémarrage pour Memtest86+"
                unmount_all
                systemctl reboot
            fi ;;
    esac
}

# --- 10. Bureau à distance ------------------------------------------------------
module_remote() {
    TB_MODULE="bureau-distance"
    if ! have_display; then
        ui_msg "Bureau à distance" "Remmina (RDP, VNC, SSH) a besoin du mode graphique.\n\nDepuis le mode console : sudo systemctl start lightdm"
        return 0
    fi
    local user
    user="$(desktop_user)"
    log "lancement de Remmina pour ${user}"
    if [[ -n "${user}" && "${user}" != root ]]; then
        runuser -u "${user}" -- env DISPLAY="${DISPLAY:-}" XAUTHORITY="${XAUTHORITY:-/home/${user}/.Xauthority}" \
            DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u "${user}")/bus}" \
            remmina >/dev/null 2>&1 &
    else
        remmina >/dev/null 2>&1 &
    fi
    disown
    ui_msg "Bureau à distance" "Remmina s'ouvre dans une nouvelle fenêtre.\n\nRDP Windows : protocole RDP, adresse IP ou nom du PC, compte du domaine (DOMAINE\\\\utilisateur)."
}
