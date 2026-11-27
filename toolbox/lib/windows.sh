# shellcheck shell=bash
# shellcheck disable=SC2034 # TB_MODULE est lu par log() (common.sh)
# toolbox/lib/windows.sh — détection des partitions Windows (lecture seule)

# windows_scan : une ligne par partition NTFS/BitLocker
#   « /dev/sda3|etat|users|sam »
#   etat  : ok | hibernated | unclean | bitlocker | error
#   users : nombre de profils dans Users/ (0 si absent)
#   sam   : 1 si Windows/System32/config/SAM existe
windows_scan() {
    local p fs state mp users sam
    while read -r p; do
        fs="$(fs_type "$p")"
        case "${fs}" in
            BitLocker) printf '%s|bitlocker|0|0\n' "$p"; continue ;;
            ntfs) ;;
            *) continue ;;
        esac
        state="$(ntfs_state "$p")"
        mp="$(mount_ro "$p" 2>/dev/null)" || { printf '%s|error|0|0\n' "$p"; continue; }
        users=0; sam=0
        [[ -d "${mp}/Users" ]] && users="$(windows_profiles "${mp}" | wc -l)"
        [[ -f "${mp}/Windows/System32/config/SAM" ]] && sam=1
        printf '%s|%s|%s|%s\n' "$p" "${state}" "${users}" "${sam}"
    done < <(list_partitions)
}

# Profils utilisateurs réels d'un Windows monté (un nom par ligne)
windows_profiles() {
    local d name
    for d in "$1"/Users/*/; do
        name="$(basename "$d")"
        case "${name,,}" in
            "all users"|default|"default user"|defaultapppool|"public"|desktop.ini) continue ;;
        esac
        [[ -L "${d%/}" ]] && continue
        printf '%s\n' "${name}"
    done
}

state_label() {
    case "$1" in
        ok) echo "" ;;
        hibernated) echo " — veille prolongée / Fast Startup" ;;
        unclean) echo " — non démontée proprement" ;;
        bitlocker) echo " — BITLOCKER (verrouillée)" ;;
        *) echo " — illisible" ;;
    esac
}

# choose_windows "Titre" users|sam -> partition choisie (stdout)
# Ne propose que les partitions qui ont Users/ (users) ou la base SAM (sam) ;
# les partitions BitLocker sont listées pour information.
choose_windows() {
    local title="$1" need="$2" line p state users sam items=() bitlocker=()
    ui_info "${title}" "Recherche des partitions Windows (lecture seule)…"
    while IFS='|' read -r p state users sam; do
        if [[ "${state}" == bitlocker ]]; then
            bitlocker+=("$p")
            items+=("$p" "$(part_desc "$p")$(state_label bitlocker)")
            continue
        fi
        [[ "${need}" == users && "${users}" -eq 0 ]] && continue
        [[ "${need}" == sam && "${sam}" -eq 0 ]] && continue
        line="$(part_desc "$p")"
        [[ "${need}" == users ]] && line+=" — ${users} profil(s)"
        items+=("$p" "${line}$(state_label "${state}")")
    done < <(windows_scan)
    log "partitions Windows : ${items[*]:-aucune}"
    if ((${#items[@]} == 0)); then
        ui_msg "${title}" "Aucune partition Windows trouvée.\n\nVérifier que le disque est bien détecté (Infos machine) et que le contrôleur n'est pas en mode RAID/RST (à passer en AHCI dans le BIOS)."
        return 1
    fi
    p="$(ui_menu "${title}" "Partition Windows :" "${items[@]}")" || return 1
    if [[ " ${bitlocker[*]} " == *" $p "* ]]; then
        ui_msg "BitLocker détecté" "$p : ${MSG_BITLOCKER}"
        log "partition BitLocker choisie, abandon : $p"
        return 1
    fi
    printf '%s' "$p"
}

# Lecture d'une valeur du registre Windows (ruche ouverte en lecture seule)
reg_get() { hivexget "$1" "$2" "$3" 2>/dev/null | tr -d '\r'; }

# windows_info /point/de/montage -> résumé du Windows installé (registre)
windows_info() {
    local mp="$1" sw sy k name build ubr disp inst cur cs comp dom last
    sw="${mp}/Windows/System32/config/SOFTWARE"
    sy="${mp}/Windows/System32/config/SYSTEM"
    [[ -r "${sw}" ]] || return 1
    k='Microsoft\Windows NT\CurrentVersion'
    name="$(reg_get "${sw}" "${k}" ProductName)"
    build="$(reg_get "${sw}" "${k}" CurrentBuild)"
    ubr="$(reg_get "${sw}" "${k}" UBR)"
    disp="$(reg_get "${sw}" "${k}" DisplayVersion)"
    [[ -z "${disp}" ]] && disp="$(reg_get "${sw}" "${k}" ReleaseId)"
    inst="$(reg_get "${sw}" "${k}" InstallDate)"
    last="$(reg_get "${sw}" 'Microsoft\Windows\CurrentVersion\Authentication\LogonUI' LastLoggedOnUser)"
    # Windows 11 garde « Windows 10 » dans ProductName : correction d'après le build
    if [[ "${build}" =~ ^[0-9]+$ ]] && ((build >= 22000)); then name="${name/Windows 10/Windows 11}"; fi
    if [[ -r "${sy}" ]]; then
        cur="$(reg_get "${sy}" Select Current)"
        printf -v cs 'ControlSet%03d' "${cur:-1}"
        comp="$(reg_get "${sy}" "${cs}\\Control\\ComputerName\\ComputerName" ComputerName)"
        dom="$(reg_get "${sy}" "${cs}\\Services\\Tcpip\\Parameters" Domain)"
    fi
    printf '  Version       : %s%s (build %s%s)\n' "${name:-inconnue}" "${disp:+ ${disp}}" "${build:-?}" "${ubr:+.${ubr}}"
    printf '  Nom du PC     : %s\n' "${comp:-?}"
    [[ -n "${dom}" ]] && printf '  Domaine DNS   : %s\n' "${dom}"
    [[ -n "${last}" ]] && printf '  Dernier login : %s\n' "${last}"
    [[ "${inst}" =~ ^[0-9]+$ ]] && printf '  Installé le   : %s\n' "$(date -d "@${inst}" '+%d/%m/%Y')"
    return 0
}

# windows_report : section « WINDOWS » du rapport machine
windows_report() {
    local p state users sam mp found=0
    while IFS='|' read -r p state users sam; do
        found=1
        printf '  %s (%s)%s\n' "$p" "$(part_desc "$p")" "$(state_label "${state}")"
        if [[ "${state}" == bitlocker ]]; then
            printf '  → chiffrée : informations illisibles sans la clé de récupération\n\n'
            continue
        fi
        if ((sam)) && mp="$(mount_ro "$p" 2>/dev/null)"; then
            windows_info "${mp}"
            ((users)) && printf '  Profils       : %s\n' "$(windows_profiles "${mp}" | paste -sd ' ')"
        fi
        printf '\n'
    done < <(windows_scan)
    ((found)) || printf '  Aucune partition Windows détectée.\n\n'
}
