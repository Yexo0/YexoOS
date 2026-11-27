# shellcheck shell=bash
# shellcheck disable=SC2034 # TB_MODULE est lu par log() (common.sh)
# toolbox/lib/info.sh — 1. Infos machine : résumé lisible, exportable en .txt

# Valeur DMI/SMBIOS ; les textes de remplissage des fabricants deviennent « non renseigné »
dmi() {
    local v
    v="$(dmidecode -s "$1" 2>/dev/null | grep -v '^#' | head -n1 | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    case "${v,,}" in
        ""|"not specified"|"not settable"|"not applicable"|"to be filled by o.e.m."|"default string"|"none"|"0") echo "non renseigné" ;;
        *) printf '%s\n' "${v}" ;;
    esac
}

# Clé de produit Windows OEM inscrite dans le firmware (table ACPI MSDM)
oem_key() {
    local t=/sys/firmware/acpi/tables/MSDM
    [[ -r "$t" ]] || return 0
    tail -c 29 "$t" 2>/dev/null | tr -cd 'A-Z0-9-'
}

secure_boot_state() {
    local f
    f="$(compgen -G '/sys/firmware/efi/efivars/SecureBoot-*' | head -n1)"
    [[ -n "$f" ]] || { echo "n/a"; return; }
    case "$(od -An -t u1 -j4 -N1 "$f" 2>/dev/null | tr -d ' ')" in
        1) echo "activé" ;;
        0) echo "désactivé" ;;
        *) echo "inconnu" ;;
    esac
}

battery_info() {
    local b full design now status
    for b in /sys/class/power_supply/BAT*; do
        [[ -d "$b" ]] || continue
        full="$(cat "$b/energy_full" 2>/dev/null || cat "$b/charge_full" 2>/dev/null)"
        design="$(cat "$b/energy_full_design" 2>/dev/null || cat "$b/charge_full_design" 2>/dev/null)"
        now="$(cat "$b/capacity" 2>/dev/null)"
        status="$(cat "$b/status" 2>/dev/null)"
        if [[ -n "${full}" && -n "${design}" && "${design}" -gt 0 ]]; then
            printf '  %-14s charge %s %% (%s), santé %d %% de la capacité d'"'"'origine\n' \
                "$(basename "$b")" "${now:-?}" "${status:-?}" $((full * 100 / design))
        else
            printf '  %-14s charge %s %% (%s)\n' "$(basename "$b")" "${now:-?}" "${status:-?}"
        fi
    done
}

# Génère le rapport complet sur stdout
machine_report() {
    local boot_mode="BIOS (Legacy)"
    [[ -d /sys/firmware/efi ]] && boot_mode="UEFI (Secure Boot : $(secure_boot_state))"
    local ram_total
    ram_total="$(LC_ALL=C free -h --si | awk '/^Mem:/ { print $2 }')"

    printf '%s — rapport machine — %s\n' "${DISTRO_NAME}" "$(date '+%d/%m/%Y %H:%M')"
    printf '%s\n\n' "================================================================"

    printf 'MACHINE\n'
    printf '  Fabricant     : %s\n' "$(dmi system-manufacturer)"
    printf '  Modèle        : %s %s\n' "$(dmi system-product-name)" "$(dmi system-version)"
    printf '  N° de série   : %s\n' "$(dmi system-serial-number)"
    printf '  UUID          : %s\n' "$(dmi system-uuid)"
    printf '  Type          : %s\n' "$(dmi chassis-type)"
    local key; key="$(oem_key)"
    [[ -n "${key}" ]] && printf '  Clé Windows OEM (firmware) : %s\n' "${key}"
    printf '\nCARTE MÈRE / BIOS\n'
    local board
    board="$(printf '%s %s' "$(dmi baseboard-manufacturer)" "$(dmi baseboard-product-name)" | sed 's/non renseigné//g; s/^ *//; s/ *$//')"
    printf '  Carte mère    : %s (série %s)\n' "${board:-non renseignée}" "$(dmi baseboard-serial-number)"
    printf '  BIOS          : %s, version %s du %s\n' "$(dmi bios-vendor)" "$(dmi bios-version)" "$(dmi bios-release-date)"
    printf '  Démarrage     : %s\n' "${boot_mode}"

    printf '\nPROCESSEUR\n'
    LC_ALL=C lscpu 2>/dev/null | awk -F: '
        /^Model name/            { gsub(/^ +/, "", $2); m = $2 }
        /^Socket\(s\)/           { gsub(/ /, "", $2); s = $2 }
        /^Core\(s\) per socket/  { gsub(/ /, "", $2); c = $2 }
        /^CPU\(s\):/             { gsub(/ /, "", $2); t = $2 }
        /^CPU max MHz/           { gsub(/ /, "", $2); f = int($2) }
        END { printf "  %s\n  %s cœur(s) / %s thread(s)%s\n", m, c * (s ? s : 1), t, (f ? ", " f " MHz max" : "") }'

    printf '\nMÉMOIRE (%s au total)\n' "${ram_total}"
    dmidecode -t memory 2>/dev/null | awk -F': ' '
        /^Memory Device/ { inside = 1; size = type = speed = man = part = loc = "" ; next }
        inside && /^\tSize/          { size = $2 }
        inside && /^\tType:/         { type = $2 }
        inside && /^\tSpeed/         { speed = $2 }
        inside && /^\tManufacturer/  { man = $2 }
        inside && /^\tPart Number/   { part = $2 }
        inside && /^\tLocator/       { loc = $2 }
        inside && /^$/ {
            inside = 0
            if (size ~ /No Module|^$/) printf "  %-12s vide\n", loc
            else printf "  %-12s %s %s %s — %s %s\n", loc, size, type, speed, man, part
        }'

    printf '\nDISQUES\n'
    local d
    while read -r d; do
        printf '  %-14s %s (%s)\n' "$d" "$(disk_desc "$d")" \
            "$( [[ "$(lsblk -dno ROTA "$d" | tr -d ' ')" == 1 ]] && echo "mécanique" || echo "SSD" )"
        lsblk -no NAME,SIZE,FSTYPE,LABEL "$d" 2>/dev/null | tail -n +2 | sed 's/^/                 /'
    done < <(list_disks)

    printf '\nWINDOWS\n'
    windows_report

    printf 'CARTE GRAPHIQUE\n'
    lspci 2>/dev/null | grep -Ei 'vga|3d|display' | sed 's/^[0-9a-f:.]* /  /'

    printf '\nRÉSEAU\n'
    ip -br link 2>/dev/null | awk '$1 != "lo" { printf "  %-16s %-8s %s\n", $1, $2, $3 }'
    lspci 2>/dev/null | grep -Ei 'ethernet|network' | sed 's/^[0-9a-f:.]* /  /'

    local bat; bat="$(battery_info)"
    [[ -n "${bat}" ]] && printf '\nBATTERIE\n%s\n' "${bat}"
    printf '\n'
}

# Identifiant court de la machine pour les noms de fichiers : n° de série, sinon nom d'hôte
serial_id() {
    local s
    s="$(dmi system-serial-number)"
    [[ "${s}" == "non renseigné" ]] && s=""
    s="$(tr -cd 'A-Za-z0-9_-' <<<"${s}")"
    printf '%s' "${s:-$(uname -n)}"
}

module_info() {
    TB_MODULE="infos"
    local report="/tmp/infos-machine.txt"
    ui_info "Infos machine" "Collecte des informations…"
    machine_report >"${report}" 2>/dev/null
    log "rapport machine généré"
    while true; do
        local choice
        choice="$(ui_menu "Infos machine" "Résumé de la machine :" \
            voir "Afficher le rapport" \
            export "Exporter en .txt (clé USB, disque externe ou /tmp)")" || return 0
        case "${choice}" in
            voir) ui_text "Infos machine" "${report}" ;;
            export) export_report "${report}" ;;
        esac
    done
}

# export_report fichier : copie le rapport vers une destination choisie
export_report() {
    local report="$1" dest name
    dest="$(choose_destination "Exporter le rapport")" || return 0
    name="infos-$(serial_id)-$(date +%Y%m%d-%H%M).txt"
    if cp -- "${report}" "${dest}/${name}"; then
        sync
        log "rapport exporté : ${dest}/${name}"
        ui_msg "Export terminé" "Rapport enregistré :\n${dest}/${name}"
    else
        ui_msg "Erreur" "Impossible d'écrire dans ${dest}."
    fi
    [[ "${dest}" != /tmp ]] && unmount_path "${dest}"
}
