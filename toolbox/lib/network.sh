# shellcheck shell=bash
# shellcheck disable=SC2034 # TB_MODULE est lu par log() (common.sh)
# toolbox/lib/network.sh — 3. Réseau : IP, passerelle, DNS, test internet,
# voisin LLDP/CDP (port de switch), scan du sous-réseau, configuration.

network_summary() {
    local gw dns
    printf 'Réseau — %s\n' "$(date '+%d/%m/%Y %H:%M')"
    printf '%s\n\n' "================================================================"
    printf 'INTERFACES\n'
    ip -br addr 2>/dev/null | awk '$1 != "lo" { printf "  %-16s %-8s %s\n", $1, $2, $3 " " $4 }'
    printf '\nADRESSES MAC\n'
    ip -br link 2>/dev/null | awk '$1 != "lo" { printf "  %-16s %s\n", $1, $3 }'
    printf '\nCONNEXIONS NETWORKMANAGER\n'
    nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device 2>/dev/null \
        | awk -F: '$1 != "lo" { printf "  %-16s %-10s %-14s %s\n", $1, $2, $3, $4 }'
    gw="$(ip -4 route show default 2>/dev/null | awk '{ print $3 " (" $5 ")" }' | paste -sd ' ')"
    printf '\nPASSERELLE\n  %s\n' "${gw:-aucune}"
    dns="$(resolvectl dns 2>/dev/null | awk -F': ' 'NF > 1 && $2 != "" { print "  " $0 }')"
    printf '\nDNS\n%s\n' "${dns:-  aucun}"
    local dom
    dom="$(resolvectl domain 2>/dev/null | awk -F': ' 'NF > 1 && $2 != "" { print "  " $0 }')"
    [[ -n "${dom}" ]] && printf '\nDOMAINES DE RECHERCHE\n%s\n' "${dom}"
    printf '\nTEST INTERNET\n'
    internet_test | sed 's/^/  /'
}

# Diagnostic pas à pas : passerelle -> IP publique -> DNS -> HTTPS
internet_test() {
    local gw
    gw="$(ip -4 route show default 2>/dev/null | awk 'NR == 1 { print $3 }')"
    if [[ -z "${gw}" ]]; then
        echo "✗ Pas de passerelle par défaut : pas d'adresse IP (DHCP ?) ou câble débranché."
        return 1
    fi
    if ping -c2 -W2 "${gw}" >/dev/null 2>&1; then
        echo "✓ Passerelle ${gw} joignable"
    else
        echo "~ Passerelle ${gw} ne répond pas au ping (peut être filtré)"
    fi
    if internet_ok; then
        echo "✓ Internet joignable (ping 1.1.1.1 / 8.8.8.8)"
    else
        echo "✗ Internet injoignable par IP : pare-feu, proxy obligatoire ou pas d'accès."
    fi
    if getent ahosts archlinux.org >/dev/null 2>&1; then
        echo "✓ Résolution DNS OK"
    else
        echo "✗ Résolution DNS en échec : vérifier les serveurs DNS."
        return 1
    fi
    local code
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 https://archlinux.org 2>/dev/null)"
    if [[ "${code}" =~ ^[23] ]]; then
        echo "✓ Web (HTTPS) OK"
    else
        echo "✗ HTTPS en échec (code ${code:-aucun}) : proxy ou filtrage web ?"
    fi
}

# Voisins LLDP/CDP vus par lldpd (le switch annonce toutes les 30 s environ)
lldp_report() {
    lldpcli -f keyvalue show neighbors details 2>/dev/null | awk '
        {
            eq = index($0, "="); full = substr($0, 1, eq - 1); val = substr($0, eq + 1)
            split(full, k, "."); i = k[2]; key = substr(full, length(k[1]) + length(k[2]) + 3)
            seen[i] = 1
        }
        key ~ /^chassis\.(mac|local|ip)$/                 { if (!(i in cid)) cid[i] = val }
        key ~ /^chassis(\..*)?\.name$/                    { name[i] = val }
        key ~ /^chassis(\..*)?\.descr$/                   { descr[i] = val }
        key ~ /^chassis(\..*)?\.mgmt-ip$/                 { ip[i] = ip[i] (ip[i] != "" ? ", " : "") val }
        key ~ /^port\.(ifname|local|mac)$/               { if (!(i in port)) port[i] = val }
        key == "port.descr"                               { pdescr[i] = val }
        key == "vlan.vlan-id"                             { vlan[i] = vlan[i] (vlan[i] != "" ? ", " : "") val }
        key == "via"                                      { proto[i] = val }
        key == "port.auto-negotiation.current"            { speed[i] = val }
        END {
            n = 0
            for (i in seen) {
                n++
                printf "Interface locale : %s (protocole %s)\n", i, proto[i]
                printf "  Switch         : %s\n", (name[i] != "" ? name[i] : cid[i])
                if (ip[i] != "")     printf "  IP du switch   : %s\n", ip[i]
                printf "  Port           : %s%s\n", port[i], (pdescr[i] != "" ? " (" pdescr[i] ")" : "")
                if (vlan[i] != "")   printf "  VLAN           : %s\n", vlan[i]
                if (speed[i] != "")  printf "  Négociation    : %s\n", speed[i]
                if (descr[i] != "")  printf "  Modèle         : %s\n", substr(descr[i], 1, 70)
                printf "\n"
            }
            if (n == 0) exit 1
        }'
}

network_lldp() {
    systemctl is-active --quiet lldpd || run_logged systemctl start lldpd
    local out i
    out="$(lldp_report)"
    if [[ -z "${out}" ]]; then
        # Attente des annonces du switch (jusqu'à 65 s)
        for i in $(seq 0 5 65); do
            printf 'XXX\n%d\nAttente des annonces LLDP/CDP du switch… (%d s)\nXXX\n' $((i * 100 / 65)) "$i"
            out="$(lldp_report)" && break
            sleep 5
        done | dialog --backtitle "${BACKTITLE}" --title " Voisin LLDP / CDP " --gauge "" 8 70 0 >/dev/tty
        out="$(lldp_report)"
    fi
    if [[ -n "${out}" ]]; then
        log "LLDP : $(tr '\n' ' ' <<<"${out}")"
        printf '%s\n' "${out}" >/tmp/lldp.txt
        ui_text "Voisin LLDP / CDP (port de switch)" /tmp/lldp.txt
    else
        log "LLDP : aucun voisin"
        ui_msg "Voisin LLDP / CDP" "Aucune annonce LLDP ni CDP reçue en 65 secondes.\n\nCauses possibles :\n- câble branché sur une box, un petit switch non administrable ou une prise murale non brassée ;\n- LLDP/CDP désactivé sur le switch ;\n- interface sans lien (vérifier le voyant et « Résumé »)."
    fi
}

network_scan() {
    local items=() iface cidr
    while read -r iface cidr; do
        items+=("${iface}" "${cidr}")
    done < <(ip -o -4 addr show scope global 2>/dev/null | awk '{ print $2, $4 }')
    ((${#items[@]})) || { ui_msg "Scan du réseau" "Aucune interface avec une adresse IPv4."; return; }
    iface="$(ui_menu "Scan du réseau" "Interface à scanner :" "${items[@]}")" || return
    cidr="$(ip -o -4 addr show dev "${iface}" scope global | awk 'NR == 1 { print $4 }')"
    local prefix="${cidr#*/}"
    if ((prefix < 22)); then
        ui_yesno "Grand réseau" "Le réseau ${cidr} est grand (/${prefix}). Le scan ARP peut prendre plusieurs minutes.\n\nContinuer ?" --defaultno || return
    fi
    ui_yesno "Scan du réseau" "Scan ARP de ${cidr} sur ${iface}.\n\nÀ utiliser uniquement sur un réseau où vous êtes autorisé (certains systèmes de sécurité signalent les scans)." || return
    ui_info "Scan du réseau" "Scan ARP de ${cidr} en cours…"
    log "scan ARP ${cidr} (${iface})"
    {
        printf 'Appareils sur %s (%s) — %s\n\n' "${cidr}" "${iface}" "$(date '+%d/%m/%Y %H:%M')"
        printf '%-16s %-18s %s\n' "IP" "MAC" "Fabricant"
        arp-scan --interface="${iface}" --localnet --retry=2 --quiet --plain 2>/dev/null \
            | sort -t. -k1,1n -k2,2n -k3,3n -k4,4n -u \
            | awk -F'\t' '{ printf "%-16s %-18s %s\n", $1, $2, $3 }'
    } >/tmp/scan-reseau.txt
    printf '\n%s appareil(s)\n' "$(($(wc -l </tmp/scan-reseau.txt) - 3))" >>/tmp/scan-reseau.txt
    cat /tmp/scan-reseau.txt >>"${LOG_FILE}"
    ui_text "Scan du réseau" /tmp/scan-reseau.txt
    local target
    target="$(ui_input "Scan de ports" "Scanner les ports courants d'une IP ? (laisser vide pour non)" "")" || return
    [[ -n "${target}" ]] || return
    if [[ ! "${target}" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
        ui_msg "Scan de ports" "Adresse IP invalide : ${target}"
        return
    fi
    ui_live "Ports ouverts de ${target}" nmap -Pn --top-ports 100 -T4 --open "${target}"
}

# Diagnostic d'une machine distante : DNS, ping, chemin réseau, ports courants
network_target() {
    local target
    target="$(ui_input "Tester une adresse" "Nom ou adresse IP à tester (serveur, imprimante, site web…) :" "")" || return
    [[ -n "${target}" ]] || return
    if [[ ! "${target}" =~ ^[A-Za-z0-9._:-]+$ ]]; then
        ui_msg "Tester une adresse" "Nom ou adresse invalide : ${target}"
        return
    fi
    log "test de ${target}"
    # shellcheck disable=SC2016 # script passé à bash -c, la cible arrive en $1
    ui_live "Test de ${target}" bash -c '
        t="$1"
        echo "== Résolution DNS"; getent ahosts "$t" | awk "{ print \"  \" \$1 }" | sort -u || echo "  échec"
        echo; echo "== Ping (4 paquets)"; ping -c4 -W2 "$t" 2>&1 | tail -n 3
        echo; echo "== Chemin réseau (mtr, 5 cycles)"; mtr -rwnc 5 "$t" 2>&1 | tail -n +2
        echo; echo "== Ports courants (SSH, DNS, HTTP(S), SMB, RDP, LDAP, WinRM)"
        nmap -Pn -T4 -p 22,53,80,443,445,3389,389,636,5985 "$t" 2>&1 | grep -E "^[0-9]+/|Host seems down"
    ' _ "${target}"
}

module_network() {
    TB_MODULE="reseau"
    local choice
    while true; do
        choice="$(ui_menu "Réseau" "Diagnostic réseau :" \
            resume "IP, passerelle, DNS et test internet" \
            lldp "Voisin LLDP / CDP : sur quel port de switch suis-je branché ?" \
            cible "Tester une adresse (DNS, ping, chemin réseau, ports)" \
            scan "Scanner le sous-réseau (appareils, puis ports d'une IP)" \
            config "Configurer le réseau (Wi-Fi, IP fixe…) avec nmtui" \
            export "Exporter le résumé réseau en .txt")" || return 0
        case "${choice}" in
            resume)
                ui_info "Réseau" "Diagnostic en cours…"
                network_summary >/tmp/reseau.txt 2>&1
                log "résumé réseau : $(grep -E '✓|✗|~' /tmp/reseau.txt | tr '\n' ' ')"
                ui_text "Réseau" /tmp/reseau.txt ;;
            lldp) network_lldp ;;
            cible) network_target ;;
            scan) network_scan ;;
            config) run_fullscreen nmtui ;;
            export)
                network_summary >/tmp/reseau.txt 2>&1
                lldp_report >>/tmp/reseau.txt 2>/dev/null
                export_report /tmp/reseau.txt ;;
        esac
    done
}
