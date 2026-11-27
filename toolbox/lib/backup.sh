# shellcheck shell=bash
# shellcheck disable=SC2034 # TB_MODULE est lu par log() (common.sh)
# toolbox/lib/backup.sh — 4. Sauvegarde : copie rsync des profils Windows
# (Users/) ou des journaux de diagnostic (événements, minidumps BSOD…) vers une
# clé, un disque externe ou un partage réseau, avec progression.
# Source montée en lecture seule ; destination en écriture après confirmation.

readonly BACKUP_EXCLUDES=(
    "AppData/Local/Temp/"
    "AppData/Local/Microsoft/Windows/INetCache/"
    "AppData/Local/Microsoft/Windows/WebCache/"
    "AppData/Local/Microsoft/Windows/Explorer/"
    "AppData/Local/Microsoft/WindowsApps/"
    "AppData/Local/Packages/*/AC/"
    "AppData/Local/Packages/*/LocalCache/"
    "AppData/Local/CrashDumps/"
    "AppData/Local/D3DSCache/"
    "AppData/Local/Google/Chrome/User Data/*/Cache/"
    "AppData/Local/Google/Chrome/User Data/*/Code Cache/"
    "AppData/Local/Microsoft/Edge/User Data/*/Cache/"
    "AppData/Local/Microsoft/Edge/User Data/*/Code Cache/"
    "AppData/Local/Mozilla/Firefox/Profiles/*/cache2/"
    "*.ost"
    "NTUSER.DAT*"
    "ntuser.dat*"
    "UsrClass.dat*"
)

module_backup() {
    TB_MODULE="sauvegarde"
    local choice
    choice="$(ui_menu "Sauvegarde" "Que sauvegarder ?" \
        profils "Données des utilisateurs (dossier Users : Bureau, Documents…)" \
        journaux "Journaux Windows et rapports de plantage (BSOD) pour diagnostic")" || return 0
    case "${choice}" in
        profils) backup_profiles ;;
        journaux) backup_windows_logs ;;
    esac
}

backup_profiles() {
    local src_dev src_mp src_disk profiles=() mode dest_desc dest_mp dest_fs
    src_dev="$(choose_windows "Sauvegarde : source" users)" || return 0
    src_mp="$(mount_ro "${src_dev}")" || return 0
    src_disk="$(parent_disk "${src_dev}")"
    if [[ "$(ntfs_state "${src_dev}")" == hibernated ]]; then
        ui_msg "Veille prolongée" "Windows est en veille prolongée / Fast Startup sur ${src_dev}.\n\nLa sauvegarde reste possible (lecture seule), mais les fichiers ouverts au moment de la mise en veille peuvent être incomplets."
    fi

    # Choix des profils
    local items=() name
    while read -r name; do
        items+=("${name}" "" on)
    done < <(windows_profiles "${src_mp}")
    [[ -d "${src_mp}/Users/Public" ]] && items+=("Public" "(dossier partagé)" off)
    local choice
    choice="$(dialog --backtitle "${BACKTITLE}" --title " Profils à sauvegarder " --stdout \
        --separate-output --checklist "Espace pour cocher / décocher :" 0 0 $((${#items[@]} / 3)) "${items[@]}")" || return 0
    mapfile -t profiles <<<"${choice}"
    [[ -n "${choice}" ]] || profiles=()
    ((${#profiles[@]})) || { ui_msg "Sauvegarde" "Aucun profil sélectionné."; return 0; }

    mode="$(ui_menu "Contenu" "Que copier ?" \
        complet "Profils complets (Bureau, Documents… + AppData : signatures, PST, favoris)" \
        docs "Données seulement (sans AppData, plus rapide)")" || return 0

    # Liste d'exclusions
    local excl="/tmp/backup-exclude.txt"
    printf '%s\n' "${BACKUP_EXCLUDES[@]}" >"${excl}"
    [[ "${mode}" == docs ]] && printf 'AppData/\n' >>"${excl}"

    # Taille à copier
    ui_info "Sauvegarde" "Calcul de la taille des données…"
    local srcs=() p total
    for p in "${profiles[@]}"; do srcs+=("${src_mp}/Users/${p}"); done
    total="$(du -sb --exclude-from="${excl}" "${srcs[@]}" 2>/dev/null | awk '{ s += $1 } END { print s + 0 }')"
    log "source ${src_dev} : ${profiles[*]} (${mode}), $(human "${total}")"

    # Destination : disque externe (pas le disque source) ou partage réseau
    ui_msg "Sauvegarde" "$(human "${total}") à copier.\n\nChoisir maintenant la destination (disque externe ou partage réseau)."
    dest_mp="$(choose_destination "Sauvegarde : destination" "${src_disk}" notmp)" || return 0
    dest_fs="$(findmnt -no FSTYPE -T "${dest_mp}" 2>/dev/null)"
    dest_desc="$(findmnt -no SOURCE -T "${dest_mp}" 2>/dev/null)"

    local avail
    avail="$(df -B1 --output=avail "${dest_mp}" | tail -n1 | tr -d ' ')"
    if ((avail < total)); then
        ui_msg "Espace insuffisant" "Destination : $(human "${avail}") libres pour $(human "${total}") à copier.\n\nChoisir un autre disque ou l'option « Données seulement »."
        unmount_path "${dest_mp}"
        return 0
    fi
    if [[ "${dest_fs}" == vfat ]]; then
        ui_yesno "Destination en FAT32" "La destination est en FAT32 : les fichiers de plus de 4 Go ne pourront pas être copiés (ils seront listés dans le rapport).\n\nContinuer ?" --defaultno \
            || { unmount_path "${dest_mp}"; return 0; }
    fi

    local serial target
    serial="$(serial_id)"
    target="${dest_mp}/${DISTRO_ID}-sauvegardes/${serial}_$(date +%Y%m%d-%H%M)"
    mkdir -p -- "${target}/Users"

    # Options rsync : sans permissions/propriétaires (NTFS, FAT, exFAT), sans liens
    # (les jonctions Windows comme « Application Data » sont ignorées)
    local rsync_opts=(-rt --modify-window=2 --no-inc-recursive --info=progress2 --human-readable
                      --exclude-from="${excl}")
    local errlog="${target}/erreurs-rsync.txt" rc start
    start=$(date +%s)
    log "rsync vers ${target}"
    rsync "${rsync_opts[@]}" "${srcs[@]}" "${target}/Users/" 2>"${errlog}" \
        | stdbuf -oL tr '\r' '\n' \
        | awk '$2 ~ /%$/ { pct = $2; sub("%", "", pct); printf "XXX\n%d\nCopié : %s   Vitesse : %s   Reste : %s\nXXX\n", pct, $1, $3, $4; fflush() }' \
        | dialog --backtitle "${BACKTITLE}" --title " Sauvegarde en cours " --gauge "Préparation…" 9 76 0 >/dev/tty
    rc=${PIPESTATUS[0]}
    sync

    local dur=$(( $(date +%s) - start ))
    {
        printf 'Sauvegarde %s — %s\n\n' "${DISTRO_NAME}" "$(date '+%d/%m/%Y %H:%M')"
        printf 'Machine     : %s %s (série %s)\n' "$(dmi system-manufacturer)" "$(dmi system-product-name)" "$(dmi system-serial-number)"
        printf 'Source      : %s (%s)\n' "${src_dev}" "$(disk_desc "${src_disk}")"
        printf 'Profils     : %s\n' "${profiles[*]}"
        printf 'Contenu     : %s\n' "$([[ "${mode}" == docs ]] && echo "données sans AppData" || echo "profils complets")"
        printf 'Volume      : %s en %d min %02d s\n' "$(human "${total}")" $((dur / 60)) $((dur % 60))
        printf 'Résultat    : rsync code %d\n' "${rc}"
        printf 'Exclusions  :\n'; sed 's/^/  /' "${excl}"
    } >"${target}/LISEZMOI-sauvegarde.txt"
    log "rsync terminé, code ${rc}, ${dur} s"

    local nerr
    nerr="$(grep -c . "${errlog}" 2>/dev/null)"
    [[ "${nerr:-0}" -eq 0 ]] && rm -f -- "${errlog}"
    case "${rc}" in
        0) ui_msg "Sauvegarde terminée" "Sauvegarde réussie.\n\nDossier : ${target#"${dest_mp}"/}\nsur ${dest_desc}" ;;
        23|24) ui_msg "Sauvegarde terminée avec avertissements" "La copie est terminée, mais ${nerr} fichier(s) n'ont pas pu être copiés (fichiers verrouillés, trop gros pour FAT32, ou en ligne seulement sur OneDrive).\n\nListe : erreurs-rsync.txt dans le dossier de sauvegarde." ;;
        *) ui_msg "Échec de la sauvegarde" "rsync a échoué (code ${rc}).\nDétails : ${errlog} et ${LOG_FILE}." ;;
    esac
    [[ -f "${errlog}" ]] && cat "${errlog}" >>"${LOG_FILE}"
    unmount_path "${dest_mp}"
    ui_msg "Destination" "La destination est démontée${dest_fs:+ (${dest_fs})} : le disque peut être débranché."
}

# Journaux utiles au diagnostic (chemins relatifs à la racine de Windows)
readonly WINDOWS_LOGS=(
    "Windows/Minidump"
    "Windows/System32/winevt/Logs/System.evtx"
    "Windows/System32/winevt/Logs/Application.evtx"
    "Windows/System32/winevt/Logs/Setup.evtx"
    "Windows/System32/winevt/Logs/Microsoft-Windows-Diagnostics-Performance%4Operational.evtx"
    "Windows/Panther"
    "Windows/INF/setupapi.dev.log"
    "Windows/Logs/CBS/CBS.log"
    "ProgramData/Microsoft/Windows/WER/ReportArchive"
)

backup_windows_logs() {
    local src_dev src_mp src_disk dest target f n dumps big
    src_dev="$(choose_windows "Journaux Windows : source" sam)" || return 0
    src_mp="$(mount_ro "${src_dev}")" || return 0
    src_disk="$(parent_disk "${src_dev}")"

    # Résumé des plantages avant copie
    dumps="$(find "${src_mp}/Windows/Minidump" -maxdepth 1 -iname '*.dmp' -printf '%TY-%Tm-%Td %TH:%TM  %f\n' 2>/dev/null | sort -r)"
    n="$(grep -c . <<<"${dumps}")"
    big=""
    [[ -f "${src_mp}/Windows/MEMORY.DMP" ]] && big="$(du -h "${src_mp}/Windows/MEMORY.DMP" | cut -f1)"
    # dialog réagence les retours à la ligne réels : on passe des « \n » littéraux
    local list
    list="$(head -n 8 <<<"${dumps}" | awk 'NF { printf "%s\\n", $0 }')"
    ui_msg "Plantages (BSOD)" "Minidumps trouvés : ${n}${list:+\n\nLes plus récents :\n${list}}${big:+\nVidage complet MEMORY.DMP : ${big} (non copié par défaut)}"

    dest="$(choose_destination "Journaux Windows" "${src_disk}")" || return 0
    target="${dest}/${DISTRO_ID}-journaux/$(serial_id)_$(date +%Y%m%d-%H%M)"
    mkdir -p -- "${target}"
    ui_info "Journaux Windows" "Copie des journaux…"
    log "collecte des journaux Windows de ${src_dev} vers ${target}"
    for f in "${WINDOWS_LOGS[@]}"; do
        [[ -e "${src_mp}/${f}" ]] || continue
        rsync -rt --relative "${src_mp}/./${f}" "${target}/" 2>>"${LOG_FILE}"
    done
    if [[ -n "${big}" ]] && ui_yesno "MEMORY.DMP" "Copier aussi le vidage mémoire complet MEMORY.DMP (${big}) ?" --defaultno; then
        ui_info "Journaux Windows" "Copie de MEMORY.DMP (${big})…"
        rsync -t "${src_mp}/Windows/MEMORY.DMP" "${target}/" 2>>"${LOG_FILE}"
    fi
    {
        printf 'Journaux Windows — %s\n\n' "$(date '+%d/%m/%Y %H:%M')"
        windows_info "${src_mp}"
        printf '\nMinidumps (%s) :\n%s\n' "${n}" "${dumps:-  aucun}"
        printf '\nLes fichiers .evtx s'"'"'ouvrent dans l'"'"'Observateur d'"'"'événements de Windows ;\n'
        printf 'les .dmp avec WinDbg ou BlueScreenView.\n'
    } >"${target}/LISEZMOI-journaux.txt"
    sync
    log "journaux copiés : $(du -sh "${target}" | cut -f1)"
    ui_msg "Journaux Windows" "Journaux copiés ($(du -sh "${target}" | cut -f1)) :\n${target#"${dest}"/}"
    [[ "${dest}" != /tmp ]] && unmount_path "${dest}"
    return 0
}
