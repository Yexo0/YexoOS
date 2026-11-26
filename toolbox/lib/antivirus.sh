# shellcheck shell=bash
# shellcheck disable=SC2034 # TB_MODULE est lu par log() (common.sh)
# toolbox/lib/antivirus.sh — 8. Scan antivirus (ClamAV) d'une partition, en
# lecture seule. Signatures : téléchargées si internet (en RAM), ou lues depuis
# un dossier sur une clé (main.cvd, daily.cvd…).

CLAM_DB="/var/lib/clamav"

clam_db_ready() { compgen -G "${CLAM_DB}/main.c[lv]d" >/dev/null && compgen -G "${CLAM_DB}/daily.c[lv]d" >/dev/null; }

clam_update() {
    if ! internet_ok; then
        ui_msg "Signatures" "Pas d'accès à internet.\n\nUtiliser plutôt « Signatures depuis une clé » (fichiers main.cvd, daily.cvd et bytecode.cvd téléchargés sur database.clamav.net depuis un autre PC)."
        return 1
    fi
    local avail
    avail=$(( $(awk '/^MemAvailable/ { print $2 }' /proc/meminfo) / 1024 ))
    if ((avail < 1200)); then
        ui_yesno "Signatures" "Seulement ${avail} Mo de RAM libre : les signatures (≈ 400 Mo) sont stockées en mémoire sur la clé live.\n\nContinuer quand même ?" --defaultno || return 1
    fi
    # Les signatures vont dans un tmpfs dédié pour ne pas saturer l'espace de la session live
    if ! mountpoint -q "${CLAM_DB}"; then
        run_logged mount -t tmpfs -o size=1G,mode=0755 clamav-db "${CLAM_DB}"
        chown clamav:clamav "${CLAM_DB}"
    fi
    ui_live "Mise à jour des signatures ClamAV" freshclam --stdout --datadir="${CLAM_DB}"
    clam_db_ready
}

clam_offline() {
    local dev mp dir
    dev="$(choose_partition "Signatures sur une clé" "Partition contenant les fichiers .cvd :")" || return 1
    mp="$(mount_ro "${dev}")" || return 1
    dir="$(find "${mp}" -maxdepth 4 -iname 'main.c[lv]d' -printf '%h\n' 2>/dev/null | head -n1)"
    if [[ -z "${dir}" ]]; then
        ui_msg "Signatures" "Aucun fichier main.cvd trouvé sur ${dev}."
        return 1
    fi
    CLAM_DB="${dir}"
    log "signatures ClamAV : ${CLAM_DB}"
    ui_msg "Signatures" "Signatures trouvées dans :\n${dir#"${mp}"}"
}

clam_scan() {
    if ! clam_db_ready; then
        ui_msg "Scan antivirus" "Aucune signature antivirus disponible.\nMettre à jour les signatures (internet) ou les charger depuis une clé."
        return
    fi
    local dev mp scope path report
    dev="$(choose_partition "Scan antivirus" "Partition à analyser (montée en lecture seule) :")" || return
    mp="$(mount_ro "${dev}")" || return
    path="${mp}"
    if [[ -d "${mp}/Users" ]]; then
        scope="$(ui_menu "Scan antivirus" "Étendue du scan :" \
            users "Profils utilisateurs (Users) — conseillé, plus rapide" \
            all "Toute la partition (peut prendre plus d'une heure)")" || return
        [[ "${scope}" == users ]] && path="${mp}/Users"
    fi
    report="/tmp/antivirus-$(date +%Y%m%d-%H%M).txt"
    log "clamscan ${dev} (${path})"
    {
        printf 'Scan ClamAV de %s (%s) — %s\n' "${dev}" "$(part_desc "${dev}")" "$(date '+%d/%m/%Y %H:%M')"
        printf 'Dossier analysé : %s\n\n' "${path#"${mp}"}"
    } >"${report}"
    clamscan --recursive --infected --database="${CLAM_DB}" --max-filesize=200M --max-scansize=400M \
        -- "${path}" 2>&1 \
        | tee -a "${report}" \
        | dialog --backtitle "${BACKTITLE}" --title " Scan antivirus en cours (fichiers infectés uniquement) " --programbox 0 0 >/dev/tty
    local infected
    infected="$(awk -F': ' '/^Infected files/ { print $2 }' "${report}")"
    cat "${report}" >>"${LOG_FILE}"
    if [[ "${infected:-0}" -gt 0 ]]; then
        ui_msg "Résultat du scan" "${infected} fichier(s) infecté(s) détecté(s).\n\nRien n'a été supprimé (partition en lecture seule). Traiter depuis Windows (antivirus du poste) ou sauvegarder les données saines puis réinstaller.\n\nRapport : ${report}"
    else
        ui_msg "Résultat du scan" "Aucun fichier infecté détecté.\n\nRapport : ${report}"
    fi
    ui_yesno "Rapport" "Exporter le rapport sur une clé ou un disque externe ?" --defaultno && export_report "${report}"
}

module_antivirus() {
    TB_MODULE="antivirus"
    local choice state
    while true; do
        if clam_db_ready; then state="signatures chargées (${CLAM_DB})"; else state="aucune signature chargée"; fi
        choice="$(ui_menu "Scan antivirus (ClamAV)" "État : ${state}" \
            scan "Scanner une partition (lecture seule)" \
            update "Télécharger les signatures (internet, ≈ 400 Mo en RAM)" \
            offline "Charger les signatures depuis une clé (main.cvd…)")" || return 0
        case "${choice}" in
            scan) clam_scan ;;
            update) clam_update ;;
            offline) clam_offline ;;
        esac
    done
}
