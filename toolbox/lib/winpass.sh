# shellcheck shell=bash
# shellcheck disable=SC2034 # TB_MODULE est lu par log() (common.sh)
# toolbox/lib/winpass.sh — 6. Reset de mot de passe Windows local (chntpw), guidé.
# La base SAM est lue sur une copie ; l'écriture n'a lieu qu'après confirmation,
# avec une sauvegarde de la SAM d'origine.

# Utilisateurs de la SAM : « RID|nom|admin|état » par ligne
sam_users() {
    chntpw -l "$1" 2>/dev/null | awk -F'|' '
        /^\| [0-9a-f]{4} \|/ {
            rid = $2; name = $3; adm = $4; lock = $5
            gsub(/^ +| +$/, "", rid); gsub(/^ +| +$/, "", name)
            gsub(/^ +| +$/, "", adm); gsub(/^ +| +$/, "", lock)
            print rid "|" name "|" adm "|" lock
        }'
}

module_winpass() {
    TB_MODULE="mdp-windows"
    ui_msg "Reset mot de passe Windows" "Cet outil modifie la base des comptes locaux de Windows (SAM) avec chntpw.\n\n- Comptes LOCAUX uniquement : un compte Microsoft (adresse e-mail) ou un compte de domaine AD n'est pas concerné. Dans ce cas, activer le compte Administrateur intégré et s'en servir.\n- La SAM d'origine est sauvegardée avant toute modification.\n- Impossible si le disque est chiffré BitLocker ou si Windows est en veille prolongée."

    local dev mp sam tmp_sam
    dev="$(choose_windows "Reset mot de passe : partition" sam)" || return 0
    mp="$(mount_ro "${dev}")" || return 0
    sam="${mp}/Windows/System32/config/SAM"
    tmp_sam="/tmp/SAM.lecture"
    cp -- "${sam}" "${tmp_sam}" || { ui_msg "Erreur" "Lecture de la SAM impossible."; return 0; }

    local items=() rid name adm lock desc
    while IFS='|' read -r rid name adm lock; do
        desc="${name}"
        [[ -n "${adm}" ]] && desc+="  [admin]"
        case "${lock}" in
            *dis*|*lock*) desc+="  [désactivé/verrouillé]" ;;
            *BLANK*) desc+="  [sans mot de passe]" ;;
        esac
        items+=("${rid}" "${desc}")
    done < <(sam_users "${tmp_sam}")
    ((${#items[@]})) || { ui_msg "Erreur" "Aucun compte lu dans la SAM (fichier illisible ?)."; return 0; }
    log "comptes SAM de ${dev} : ${items[*]}"

    rid="$(ui_menu "Comptes locaux" "Compte à modifier (RID — nom) :" "${items[@]}")" || return 0
    name="$(sam_users "${tmp_sam}" | awk -F'|' -v r="${rid}" '$1 == r { print $2 }')"

    local action keys label
    action="$(ui_menu "Compte ${name}" "Action :" \
        clear "Effacer le mot de passe (connexion sans mot de passe)" \
        unlock "Activer et déverrouiller le compte" \
        both "Effacer le mot de passe + activer/déverrouiller" \
        admin "Ajouter le compte au groupe Administrateurs")" || return 0
    case "${action}" in
        clear)  keys='1\nq\ny\n';      label="effacement du mot de passe de ${name}" ;;
        unlock) keys='2\nq\ny\n';      label="activation/déverrouillage de ${name}" ;;
        both)   keys='1\n2\nq\ny\n';   label="effacement du mot de passe + déverrouillage de ${name}" ;;
        admin)  keys='3\ny\nq\ny\n';   label="ajout de ${name} aux Administrateurs" ;;
    esac

    # Écriture : vérification hibernation/Fast Startup + confirmation (OUI)
    unmount_path "${mp}"
    mp="$(mount_rw "${dev}" "${label} (Windows/System32/config/SAM)")" || return 0
    sam="${mp}/Windows/System32/config/SAM"

    local backup
    backup="${sam}.${DISTRO_ID}-$(date +%Y%m%d-%H%M%S).bak"
    if ! cp -- "${sam}" "${backup}"; then
        ui_msg "Erreur" "Impossible de sauvegarder la SAM : rien n'a été modifié."
        unmount_path "${mp}"
        return 0
    fi
    cp -- "${sam}" "/tmp/SAM.origine-$(date +%H%M%S)"
    log "SAM sauvegardée : ${backup}"

    local out
    # shellcheck disable=SC2059 # séquence de touches pour le menu de chntpw
    out="$(printf "${keys}" | chntpw -u "0x${rid}" "${sam}" 2>&1)"
    printf '%s\n' "${out}" >>"${LOG_FILE}"
    sync
    if grep -q -- '- OK' <<<"${out}"; then
        log "chntpw OK : ${label}"
        local after
        after="$(sam_users "${sam}" | awk -F'|' -v r="${rid}" '$1 == r { print $2 " — " ($3 != "" ? "admin" : "standard") " — " ($4 != "" ? $4 : "actif") }')"
        ui_msg "Modification effectuée" "${label} : OK.\n\nÉtat du compte : ${after}\n\nSauvegarde de la SAM d'origine :\n${backup#"${mp}"/}\n\nAu redémarrage de Windows : si un code PIN est demandé, choisir « Options de connexion » puis le mot de passe (vide)."
    else
        log "chntpw : aucune modification écrite"
        ui_msg "Échec" "chntpw n'a pas écrit la SAM. Rien n'a été modifié.\nDétails dans ${LOG_FILE}."
    fi
    unmount_path "${mp}"
}
