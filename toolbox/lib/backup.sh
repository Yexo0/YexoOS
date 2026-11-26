# shellcheck shell=bash
# shellcheck disable=SC2034 # TB_MODULE est lu par log() (common.sh)
# toolbox/lib/backup.sh — 4. Sauvegarde de données : copie rsync des profils
# Windows (Users/) vers une clé ou un disque externe, avec progression.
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
    local src_dev src_mp src_disk profiles=() mode dest_dev dest_mp dest_fs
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
    mapfile -t profiles < <(dialog --backtitle "${BACKTITLE}" --title " Profils à sauvegarder " --stdout \
        --separate-output --checklist "Espace pour cocher / décocher :" 0 0 0 "${items[@]}") || return 0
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

    # Destination (pas sur le disque source)
    dest_dev="$(choose_partition "Sauvegarde : destination" "Disque de destination ($(human "${total}") à copier) :" \
        --fs "vfat exfat ntfs ext4 ext3 ext2 btrfs xfs f2fs" --exclude-disk "${src_disk}")" || return 0
    dest_mp="$(mount_rw "${dest_dev}" "sauvegarde de $(human "${total}") de profils Windows")" || return 0
    dest_fs="$(fs_type "${dest_dev}")"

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
    serial="$(dmidecode -s system-serial-number 2>/dev/null | head -n1 | tr -cd 'A-Za-z0-9_-')"
    target="${dest_mp}/${DISTRO_ID}-sauvegardes/${serial:-machine}_$(date +%Y%m%d-%H%M)"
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
        | dialog --backtitle "${BACKTITLE}" --title " Sauvegarde en cours " --gauge "Préparation…" 9 76 0
    rc=${PIPESTATUS[0]}
    sync

    local dur=$(( $(date +%s) - start ))
    {
        printf 'Sauvegarde %s — %s\n\n' "${DISTRO_NAME}" "$(date '+%d/%m/%Y %H:%M')"
        printf 'Machine     : %s %s (série %s)\n' "$(dmidecode -s system-manufacturer 2>/dev/null | head -n1)" \
            "$(dmidecode -s system-product-name 2>/dev/null | head -n1)" "${serial:-?}"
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
        0) ui_msg "Sauvegarde terminée" "Sauvegarde réussie.\n\nDossier : ${target#"${dest_mp}"/}\nsur ${dest_dev} ($(disk_desc "$(parent_disk "${dest_dev}")"))" ;;
        23|24) ui_msg "Sauvegarde terminée avec avertissements" "La copie est terminée, mais ${nerr} fichier(s) n'ont pas pu être copiés (fichiers verrouillés, trop gros pour FAT32, ou en ligne seulement sur OneDrive).\n\nListe : erreurs-rsync.txt dans le dossier de sauvegarde." ;;
        *) ui_msg "Échec de la sauvegarde" "rsync a échoué (code ${rc}).\nDétails : ${errlog} et ${LOG_FILE}." ;;
    esac
    [[ -f "${errlog}" ]] && cat "${errlog}" >>"${LOG_FILE}"
    unmount_path "${dest_mp}"
    ui_msg "Disque de destination" "Le disque de destination est démonté : il peut être débranché."
}
