# shellcheck shell=bash
# shellcheck disable=SC2034 # TB_MODULE est lu par log() (common.sh)
# toolbox/lib/smart.sh — 2. Santé des disques : SMART de tous les disques avec un
# verdict lisible (OK / À SURVEILLER / MORT) et la raison.

# smart_verdict /dev/sdX -> « VERDICT|raisons|heures|temp » (une ligne)
smart_verdict() {
    local d="$1" json rc opt
    # -a suffit au verdict (plus rapide que -x) ; disques en boîtier USB : pont SAT
    for opt in "" "-d sat"; do
        # shellcheck disable=SC2086 # ${opt} vide ou « -d sat »
        json="$(smartctl -a ${opt} --json=c "$d" 2>/dev/null)"
        rc=$?
        jq -e '.smart_status // .nvme_smart_health_information_log' >/dev/null 2>&1 <<<"${json}" && break
    done
    if [[ -z "${json}" ]] || ! jq -e '.smart_status // .nvme_smart_health_information_log' >/dev/null 2>&1 <<<"${json}"; then
        printf 'INCONNU|SMART indisponible (boîtier USB, carte RAID ou machine virtuelle)||\n'
        return
    fi
    jq -r --argjson rc "${rc}" '
        def attr($id): ([.ata_smart_attributes.table[]? | select(.id == $id) | .raw.value] | first) // 0;
        (.smart_status.passed) as $passed
        | (.power_on_time.hours // "") as $hours
        | (.temperature.current // "") as $temp
        | (.nvme_smart_health_information_log // null) as $nv
        | [] as $dead | [] as $warn
        | (if $passed == false then $dead + ["le disque déclare lui-même une panne (SMART FAILED)"] else $dead end) as $dead
        | (if $nv != null and (($nv.critical_warning // 0) | . != 0 and . != 2) then $dead + ["alerte critique NVMe (code \($nv.critical_warning))"] else $dead end) as $dead
        | (if $nv != null and ($nv.available_spare // 100) < ($nv.available_spare_threshold // 0) then $dead + ["réserve de cellules épuisée"] else $dead end) as $dead
        | (if attr(5) > 0 then $warn + ["\(attr(5)) secteur(s) réalloué(s)"] else $warn end) as $warn
        | (if attr(197) > 0 then $warn + ["\(attr(197)) secteur(s) en attente"] else $warn end) as $warn
        | (if attr(198) > 0 then $warn + ["\(attr(198)) secteur(s) illisible(s)"] else $warn end) as $warn
        | (if attr(187) > 0 then $warn + ["\(attr(187)) erreur(s) non corrigée(s)"] else $warn end) as $warn
        | (if attr(199) > 0 then $warn + ["\(attr(199)) erreur(s) CRC : câble ou connecteur SATA"] else $warn end) as $warn
        | (if $nv != null and ($nv.media_errors // 0) > 0 then $warn + ["\($nv.media_errors) erreur(s) média NVMe"] else $warn end) as $warn
        | (if $nv != null and ($nv.percentage_used // 0) >= 80 then $warn + ["usure \($nv.percentage_used) %"] else $warn end) as $warn
        | (if $nv != null and (($nv.critical_warning // 0) == 2) then $warn + ["température critique atteinte"] else $warn end) as $warn
        | (if ($temp | type) == "number" and $temp >= 60 then $warn + ["température élevée (\($temp) °C)"] else $warn end) as $warn
        | (if (($rc / 128 | floor) % 2) == 1 then $warn + ["échec d'"'"'un auto-test précédent"] else $warn end) as $warn
        | (if ($dead | length) > 0 then "MORT|" + ($dead + $warn | join(", "))
           elif ($warn | length) > 0 then "À SURVEILLER|" + ($warn | join(", "))
           else "OK|aucun défaut détecté" end)
          + "|\($hours)|\($temp)"
    ' <<<"${json}"
}

# Options smartctl adaptées au disque : rien, ou « -d sat » derrière un pont USB
smart_opts() {
    smartctl -i "$1" >/dev/null 2>&1 && { printf ''; return; }
    smartctl -i -d sat "$1" >/dev/null 2>&1 && printf -- '-d sat'
}

smart_report() {
    local d verdict reasons hours temp line live
    live="$(live_disk)"
    printf 'Santé des disques (SMART) — %s\n' "$(date '+%d/%m/%Y %H:%M')"
    printf '%s\n\n' "================================================================"
    printf 'Verdicts : OK = rien à signaler | À SURVEILLER = sauvegarder et planifier le\n'
    printf 'remplacement | MORT = sauvegarder immédiatement, ne plus utiliser le disque.\n\n'
    while read -r d; do
        IFS='|' read -r verdict reasons hours temp <<<"$(smart_verdict "$d")"
        line="$d"
        [[ "$d" == "${live}" ]] && line+=" (clé ${DISTRO_NAME})"
        printf '%s\n  %s\n' "${line}" "$(disk_desc "$d")"
        printf '  Verdict : %s\n' "${verdict}"
        printf '  Détail  : %s\n' "${reasons}"
        [[ -n "${hours}" ]] && printf '  Allumé  : %s h (%s jours)\n' "${hours}" "$((hours / 24))"
        [[ -n "${temp}" ]] && printf '  Temp.   : %s °C\n' "${temp}"
        printf '\n'
        log "SMART $d : ${verdict} — ${reasons}"
    done < <(list_disks)
}

module_smart() {
    TB_MODULE="smart"
    local report="/tmp/sante-disques.txt" choice d
    ui_info "Santé des disques" "Lecture des données SMART de tous les disques…"
    smart_report >"${report}" 2>/dev/null
    while true; do
        choice="$(ui_menu "Santé des disques" "Verdict SMART de chaque disque :" \
            voir "Afficher le verdict de tous les disques" \
            detail "Rapport SMART complet d'un disque (smartctl -x)" \
            test "Lancer un auto-test court (≈ 2 min, sans écriture)" \
            gui "Ouvrir GSmartControl (mode graphique)" \
            export "Exporter le verdict en .txt")" || return 0
        case "${choice}" in
            voir) ui_text "Santé des disques" "${report}" ;;
            detail|test)
                d="$(choose_disk "Choisir un disque")" || continue
                if [[ "${choice}" == detail ]]; then
                    # shellcheck disable=SC2046 # options vides ou « -d sat »
                    smartctl -x $(smart_opts "$d") "$d" >/tmp/smart-detail.txt 2>&1
                    ui_text "smartctl -x $d" /tmp/smart-detail.txt
                else
                    # shellcheck disable=SC2046
                    run_logged smartctl -t short $(smart_opts "$d") "$d"
                    ui_msg "Auto-test lancé" "Auto-test court lancé sur $d.\nRevenez dans ≈ 2 minutes et relancez « Afficher le verdict »\n(un échec d'auto-test apparaîtra dans le détail)."
                    smart_report >"${report}" 2>/dev/null
                fi ;;
            gui)
                if have_display; then
                    gsmartcontrol >/dev/null 2>&1 &
                    disown
                else
                    ui_msg "GSmartControl" "Disponible uniquement en mode graphique."
                fi ;;
            export) export_report "${report}" ;;
        esac
    done
}

# Menu de choix d'un disque entier -> stdout
choose_disk() {
    local items=() d
    while read -r d; do
        items+=("$d" "$(disk_desc "$d")")
    done < <(list_disks)
    ((${#items[@]})) || { ui_msg "$1" "Aucun disque détecté."; return 1; }
    ui_menu "$1" "Disque :" "${items[@]}"
}
