# shellcheck shell=bash
# shellcheck disable=SC2034 # variables de configuration lues par les autres modules
# toolbox/lib/common.sh — fonctions communes de la toolbox : interface (dialog),
# journal, liste des disques/partitions, montages en lecture seule par défaut,
# confirmation avant toute écriture, détection BitLocker / hibernation Windows.

# --- Configuration ------------------------------------------------------------
# /etc/distro.conf est généré par build.sh ; valeurs de repli pour un test hors ISO.
DISTRO_NAME="YexoOS"; DISTRO_ID="yexoos"; TOOLBOX_CMD="yexo"
# shellcheck source=/dev/null
[[ -r /etc/distro.conf ]] && source /etc/distro.conf

readonly LOG_FILE="/tmp/yexo-toolbox.log"
readonly MNT_BASE="/mnt/toolbox"
BACKTITLE="${DISTRO_NAME} Toolbox — journal : ${LOG_FILE}"
export DIALOGRC="${DIALOGRC:-/usr/share/distro/dialogrc}"
[[ -r "${DIALOGRC}" ]] || unset DIALOGRC

# Module courant (pour le journal)
TB_MODULE="toolbox"

# --- Journal ------------------------------------------------------------------
log() {
    printf '%s [%s] %s\n' "$(date '+%F %T')" "${TB_MODULE}" "$*" >>"${LOG_FILE}"
}

# Lance une commande en journalisant la ligne de commande et sa sortie
run_logged() {
    log "commande : $*"
    "$@" >>"${LOG_FILE}" 2>&1
    local rc=$?
    ((rc)) && log "code retour ${rc} : $*"
    return "${rc}"
}

# --- Interface (dialog) ---------------------------------------------------------
# Toutes les fonctions renvoient le code de dialog (0 = OK/Oui, 1 = Non/Annuler, 255 = Échap).
# Les fenêtres sans valeur de retour dessinent sur /dev/tty : elles peuvent être
# appelées depuis une fonction dont la sortie est capturée par $(…) sans polluer
# le résultat (ex. choose_windows affiche une infobox puis renvoie la partition).
# Les fenêtres qui renvoient une valeur utilisent --stdout (dialog dessine alors
# lui-même sur le terminal).
ui_msg() {   # ui_msg "Titre" "Texte"
    dialog --backtitle "${BACKTITLE}" --title " $1 " --msgbox "$2" 0 0 >/dev/tty
}

ui_yesno() { # ui_yesno "Titre" "Question" [--defaultno]
    dialog --backtitle "${BACKTITLE}" --title " $1 " ${3:+"$3"} --yesno "$2" 0 0 >/dev/tty
}

ui_info() {  # message affiché sans attendre (traitement en cours)
    dialog --backtitle "${BACKTITLE}" --title " $1 " --infobox "$2" 0 0 >/dev/tty
}

ui_input() { # ui_input "Titre" "Texte" "valeur par défaut" -> stdout
    dialog --backtitle "${BACKTITLE}" --title " $1 " --stdout --inputbox "$2" 0 0 "${3:-}"
}

ui_menu() {  # ui_menu "Titre" "Texte" tag1 desc1 tag2 desc2… -> tag choisi sur stdout
    local title="$1" text="$2"
    shift 2
    # Hauteur de liste = nombre d'entrées (14 max) : pas de défilement inutile
    local rows=$(($# / 2))
    ((rows > 14)) && rows=14
    dialog --backtitle "${BACKTITLE}" --title " ${title} " --stdout \
        --cancel-label "Retour" --menu "${text}" 0 0 "${rows}" "$@"
}

ui_text() {  # ui_text "Titre" fichier : affiche un fichier (défilement)
    dialog --backtitle "${BACKTITLE}" --title " $1 " --exit-label "Retour" --textbox "$2" 0 0 >/dev/tty
}

# Affiche la sortie d'une commande en direct, puis attend « OK »
ui_live() {  # ui_live "Titre" commande…
    local title="$1"
    shift
    log "commande : $*"
    "$@" 2>&1 | tee -a "${LOG_FILE}" \
        | dialog --backtitle "${BACKTITLE}" --title " ${title} " --programbox 0 0 >/dev/tty
    return "${PIPESTATUS[0]}"
}

# Écran en mode texte pour les outils interactifs (photorec, clonezilla…)
run_fullscreen() {
    log "outil interactif : $*"
    clear
    "$@"
    local rc=$?
    log "fin de $1 (code ${rc})"
    printf '\n\e[2m[Entrée pour revenir à la toolbox]\e[0m '
    read -r _
    return "${rc}"
}

human() { numfmt --to=iec --suffix=o --format='%.1f' "${1:-0}" 2>/dev/null || printf '%s o' "${1:-0}"; }

# --- Disques et partitions ------------------------------------------------------
# Disque qui porte la clé live (exclu des cibles d'écriture)
live_disk() {
    local src
    src="$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null)" || return 0
    [[ -n "${src}" ]] || return 0
    lsblk -no PKNAME "${src}" 2>/dev/null | head -n1 | sed 's|^|/dev/|'
}

# Liste des disques physiques : « /dev/sda » par ligne (sans ram, loop, cdrom, zram)
list_disks() {
    lsblk -dpno NAME,TYPE -e 1,7,11 2>/dev/null | awk '$2 == "disk" && $1 !~ /zram/ { print $1 }'
}

# Description lisible d'un disque : « Samsung SSD 870 EVO 500GB — 465,8 Gio — SATA »
disk_desc() {
    local d="$1" model size tran
    model="$(lsblk -dno MODEL "$d" 2>/dev/null | sed 's/[[:space:]]*$//')"
    size="$(lsblk -dno SIZE "$d" 2>/dev/null | tr -d ' ')"
    tran="$(lsblk -dno TRAN "$d" 2>/dev/null | tr -d ' ')"
    printf '%s — %s%s' "${model:-modèle inconnu}" "${size}" "${tran:+ — ${tran^^}}"
}

# Disque parent d'une partition (/dev/nvme0n1p3 -> /dev/nvme0n1)
parent_disk() {
    local pk
    pk="$(lsblk -no PKNAME "$1" 2>/dev/null | head -n1)"
    if [[ -n "${pk}" ]]; then printf '/dev/%s' "${pk}"; else printf '%s' "$1"; fi
}

# Type de système de fichiers (BitLocker inclus)
fs_type() { blkid -o value -s TYPE "$1" 2>/dev/null; }

# Description d'une partition : « ntfs — 237,9G — Windows »
part_desc() {
    local p="$1" fs size label
    fs="$(fs_type "$p")"
    size="$(lsblk -dno SIZE "$p" 2>/dev/null | tr -d ' ')"
    label="$(lsblk -dno LABEL "$p" 2>/dev/null)"
    [[ -z "${label}" ]] && label="$(lsblk -dno PARTLABEL "$p" 2>/dev/null)"
    printf '%s — %s%s' "${fs:-inconnu}" "${size}" "${label:+ — ${label}}"
}

# Partitions avec un système de fichiers (ou BitLocker), une par ligne
list_partitions() {
    local p fs
    while read -r p; do
        fs="$(fs_type "$p")"
        case "${fs}" in
            ""|swap|iso9660|squashfs|LVM2_member|linux_raid_member|crypto_LUKS) continue ;;
        esac
        printf '%s\n' "$p"
    done < <(lsblk -pnlo NAME,TYPE -e 1,7,11 2>/dev/null | awk '$2 == "part" || $2 == "lvm" || $2 == "crypt" { print $1 }')
}

# Menu de choix d'une partition. Options : --fs "ntfs vfat …" filtre les types,
# --exclude-disk /dev/sdX exclut un disque, --no-live exclut la clé live.
# Résultat sur stdout.
choose_partition() {
    local title="$1" text="$2"
    shift 2
    local fs_filter="" exclude="" no_live=0
    while (($#)); do
        case "$1" in
            --fs) fs_filter="$2"; shift 2 ;;
            --exclude-disk) exclude="$2"; shift 2 ;;
            --no-live) no_live=1; shift ;;
            *) shift ;;
        esac
    done
    local live p fs disk model items=()
    live="$(live_disk)"
    while read -r p; do
        [[ -n "$p" ]] || continue
        fs="$(fs_type "$p")"
        disk="$(parent_disk "$p")"
        [[ -n "${fs_filter}" && " ${fs_filter} " != *" ${fs} "* ]] && continue
        [[ -n "${exclude}" && "${disk}" == "${exclude}" ]] && continue
        ((no_live)) && [[ -n "${live}" && "${disk}" == "${live}" ]] && continue
        model="$(lsblk -dno MODEL "${disk}" 2>/dev/null | sed 's/[[:space:]]*$//')"
        items+=("$p" "$(part_desc "$p")${model:+  [${model}]}")
    done < <(list_partitions)
    if ((${#items[@]} == 0)); then
        ui_msg "${title}" "Aucune partition compatible n'a été trouvée.\n\nBranchez le disque puis réessayez."
        return 1
    fi
    ui_menu "${title}" "${text}" "${items[@]}"
}

# --- Windows : BitLocker, hibernation, état NTFS ----------------------------------
is_bitlocker() { [[ "$(fs_type "$1")" == "BitLocker" ]]; }

# État d'une partition NTFS : ok | hibernated | unclean | error
ntfs_state() {
    ntfs-3g.probe --readwrite "$1" >/dev/null 2>&1
    case $? in
        0) echo ok ;;
        14) echo hibernated ;;
        15) echo unclean ;;
        *) echo error ;;
    esac
}

readonly MSG_BITLOCKER="Cette partition est chiffrée avec BitLocker.\n\nLa toolbox ne la modifie pas et ne tente pas de la déchiffrer.\nIl faut la clé de récupération BitLocker (compte Microsoft de l'utilisateur, AD/Entra ID ou GLPI) et passer par Windows."

readonly MSG_HIBERNATED="Windows est en veille prolongée ou le « Démarrage rapide » (Fast Startup) est actif : la partition est encore « ouverte » par Windows.\n\nÉcrire dessus maintenant peut corrompre des données.\nLa toolbox refuse donc toute écriture (la lecture reste possible).\n\nPour corriger : démarrer Windows puis l'arrêter complètement (Maj + clic sur Arrêter, ou « shutdown /s /t 0 » en invite de commande), ou désactiver le Démarrage rapide dans les options d'alimentation."

readonly MSG_UNCLEAN="Le volume NTFS n'a pas été démonté proprement (coupure de courant, arrêt forcé…).\n\nLa toolbox refuse d'écrire dessus. Lancer « chkdsk /f » depuis Windows (ou l'environnement de récupération) avant de réessayer."

# --- Montage ------------------------------------------------------------------
# mount_ro /dev/sdXN -> affiche le point de montage. Lecture seule stricte
# (pas de rejeu du journal ext4/xfs). Refuse BitLocker.
# NTFS : pilote noyau ntfs3 (2 à 3 fois plus rapide que ntfs-3g/FUSE pour lire
# et sauvegarder), repli sur ntfs-3g s'il refuse le volume.
mount_ro() {
    local dev="$1" fs mp try
    local -a tries opts
    if is_bitlocker "${dev}"; then
        ui_msg "BitLocker détecté" "${dev} : ${MSG_BITLOCKER}"
        log "refus : ${dev} chiffrée BitLocker"
        return 1
    fi
    mp="$(findmnt -nro TARGET --source "${dev}" 2>/dev/null | head -n1)"
    if [[ -n "${mp}" ]]; then printf '%s' "${mp}"; return 0; fi
    fs="$(fs_type "${dev}")"
    mp="${MNT_BASE}/$(basename "${dev}")"
    mkdir -p -- "${mp}"
    case "${fs}" in
        ntfs) tries=("-t ntfs3 -o ro,noatime" "-t ntfs-3g -o ro,noatime") ;;
        ext3|ext4) tries=("-o ro,noload,noatime") ;;
        xfs) tries=("-o ro,norecovery") ;;
        *) tries=("-o ro") ;;
    esac
    for try in "${tries[@]}"; do
        read -ra opts <<<"${try}"
        if run_logged mount "${opts[@]}" -- "${dev}" "${mp}"; then
            log "monté en lecture seule : ${dev} -> ${mp} (${try})"
            printf '%s' "${mp}"
            return 0
        fi
    done
    rmdir -- "${mp}" 2>/dev/null
    ui_msg "Montage impossible" "Impossible de monter ${dev} (${fs:-type inconnu}).\nDétails dans ${LOG_FILE}."
    return 1
}

# confirm_write /dev/sdXN "action" : confirmation explicite (taper OUI) en
# affichant la partition et le disque concernés (modèle + taille).
confirm_write() {
    local dev="$1" action="$2" disk answer
    disk="$(parent_disk "${dev}")"
    answer="$(ui_input "Confirmation d'écriture" \
"ATTENTION : la toolbox va ÉCRIRE sur ce disque.

Action    : ${action}
Partition : ${dev} ($(part_desc "${dev}"))
Disque    : ${disk} ($(disk_desc "${disk}"))

Tapez OUI (en majuscules) pour confirmer :" "")" || return 1
    if [[ "${answer}" == "OUI" ]]; then
        log "écriture confirmée sur ${dev} (${disk} : $(disk_desc "${disk}")) : ${action}"
        return 0
    fi
    log "écriture annulée sur ${dev} : ${action}"
    ui_msg "Annulé" "Rien n'a été écrit."
    return 1
}

# mount_rw /dev/sdXN "action" -> point de montage, après confirmation.
# Refuse BitLocker, NTFS en veille prolongée / Fast Startup ou non démonté proprement.
mount_rw() {
    local dev="$1" action="$2" fs mp state
    if is_bitlocker "${dev}"; then
        ui_msg "BitLocker détecté" "${dev} : ${MSG_BITLOCKER}"
        log "refus : ${dev} chiffrée BitLocker"
        return 1
    fi
    fs="$(fs_type "${dev}")"
    if [[ "${fs}" == "ntfs" ]]; then
        state="$(ntfs_state "${dev}")"
        case "${state}" in
            hibernated) ui_msg "Windows en veille prolongée" "${dev} : ${MSG_HIBERNATED}"; log "refus écriture : ${dev} hibernée / Fast Startup"; return 1 ;;
            unclean) ui_msg "Volume NTFS à vérifier" "${dev} : ${MSG_UNCLEAN}"; log "refus écriture : ${dev} NTFS non démonté proprement"; return 1 ;;
            error) ui_msg "Volume NTFS illisible" "${dev} : ntfs-3g ne peut pas ouvrir ce volume en écriture (voir ${LOG_FILE})."; log "refus écriture : ${dev} ntfs-3g.probe en erreur"; return 1 ;;
        esac
    fi
    confirm_write "${dev}" "${action}" || return 1
    # Démonte un éventuel montage en lecture seule avant de remonter en écriture
    mp="$(findmnt -nro TARGET --source "${dev}" 2>/dev/null | head -n1)"
    [[ -n "${mp}" ]] && { run_logged umount -- "${mp}" || { ui_msg "Erreur" "${dev} est occupé (${mp})."; return 1; }; }
    mp="${MNT_BASE}/$(basename "${dev}")"
    mkdir -p -- "${mp}"
    local opts=(-o "rw,noatime")
    [[ "${fs}" == "ntfs" ]] && opts=(-t ntfs-3g -o "rw,noatime,big_writes")
    [[ "${fs}" == "vfat" || "${fs}" == "exfat" ]] && opts=(-o "rw,noatime,uid=0,gid=0,umask=000")
    if run_logged mount "${opts[@]}" -- "${dev}" "${mp}"; then
        log "monté en ÉCRITURE : ${dev} -> ${mp}"
        printf '%s' "${mp}"
    else
        rmdir -- "${mp}" 2>/dev/null
        ui_msg "Montage impossible" "Impossible de monter ${dev} en écriture.\nDétails dans ${LOG_FILE}."
        return 1
    fi
}

# Démonte un point de montage créé par la toolbox
unmount_path() {
    local mp="$1"
    sync
    if mountpoint -q -- "${mp}"; then
        run_logged umount -- "${mp}" || run_logged umount -l -- "${mp}"
    fi
    rmdir -- "${mp}" 2>/dev/null
    return 0
}

# Démonte tout ce que la toolbox a monté sous MNT_BASE. Les montages se font
# dans des sous-shells (mp="$(mount_ro …)"), on se base donc sur findmnt et non
# sur une liste tenue en mémoire.
unmount_all() {
    local mp
    while read -r mp; do
        [[ -n "${mp}" ]] && unmount_path "${mp}"
    done < <(findmnt -rno TARGET 2>/dev/null | grep -F "${MNT_BASE}/" | sort -r)
}

# --- Destination d'export (clé USB, disque externe, partage réseau…) -------------
# choose_destination "Titre" [disque_à_exclure] [notmp] -> dossier inscriptible sur stdout
choose_destination() {
    local title="$1" exclude="${2:-}" choice dev mp
    local -a items=(disk "Clé USB ou disque externe (montage en écriture après confirmation)"
                    smb "Partage réseau Windows / NAS (\\\\serveur\\partage)")
    [[ "${3:-}" == notmp ]] || items+=(tmp "Dossier /tmp de la session live (perdu à l'extinction)")
    choice="$(ui_menu "${title}" "Où enregistrer ?" "${items[@]}")" || return 1
    case "${choice}" in
        tmp) printf '/tmp'; return 0 ;;
        smb) mount_smb "${title}"; return ;;
    esac
    dev="$(choose_partition "${title}" "Partition de destination :" \
        --fs "vfat exfat ntfs ext4 ext3 ext2 btrfs xfs f2fs" ${exclude:+--exclude-disk "${exclude}"})" || return 1
    mp="$(mount_rw "${dev}" "${title} : enregistrer des fichiers")" || return 1
    printf '%s' "${mp}"
}

# mount_smb "Titre" -> point de montage d'un partage SMB/CIFS (identifiants demandés,
# jamais journalisés ; fichier d'identifiants temporaire supprimé après montage)
mount_smb() {
    local title="$1" share user pass domain="" mp creds
    share="$(ui_input "${title}" "Partage réseau (\\\\serveur\\partage ou //serveur/partage) :" "")" || return 1
    share="${share//\\//}"
    [[ "${share}" == //?*/?* ]] || { ui_msg "${title}" "Chemin de partage invalide : ${share}"; return 1; }
    user="$(ui_input "${title}" "Utilisateur (DOMAINE\\utilisateur, ou vide pour invité) :" "")" || return 1
    if [[ "${user}" == *\\* ]]; then domain="${user%%\\*}"; user="${user#*\\}"; fi
    if [[ -n "${user}" ]]; then
        pass="$(dialog --backtitle "${BACKTITLE}" --title " ${title} " --stdout --insecure \
            --passwordbox "Mot de passe de ${domain:+${domain}\\}${user} :" 0 0)" || return 1
    fi
    mp="${MNT_BASE}/smb-$(date +%H%M%S)"
    mkdir -p -- "${mp}"
    creds="$(mktemp /tmp/toolbox-smb.XXXXXX)"
    chmod 600 -- "${creds}"
    {
        printf 'username=%s\npassword=%s\n' "${user:-guest}" "${pass:-}"
        [[ -n "${domain}" ]] && printf 'domain=%s\n' "${domain}"
    } >"${creds}"
    ui_info "${title}" "Connexion à ${share}…"
    log "montage SMB ${share} (utilisateur ${domain:+${domain}\\}${user:-invité})"
    if mount -t cifs -o "credentials=${creds},uid=0,gid=0,file_mode=0644,dir_mode=0755,iocharset=utf8,noserverino" \
        -- "${share}" "${mp}" 2>>"${LOG_FILE}"; then
        rm -f -- "${creds}"
        log "partage monté : ${share} -> ${mp}"
        printf '%s' "${mp}"
    else
        rm -f -- "${creds}"
        rmdir -- "${mp}" 2>/dev/null
        ui_msg "${title}" "Connexion impossible à ${share}.\n\nVérifier le chemin, les identifiants, et que le PC est bien sur le réseau (menu Réseau). Détails dans ${LOG_FILE}."
        return 1
    fi
}

# --- Divers -------------------------------------------------------------------
have_display() { [[ -n "${DISPLAY:-}" || -n "${WAYLAND_DISPLAY:-}" ]]; }

internet_ok() { ping -c1 -W2 1.1.1.1 >/dev/null 2>&1 || ping -c1 -W2 8.8.8.8 >/dev/null 2>&1; }

# Utilisateur de la session graphique (la toolbox tourne en root via sudo)
desktop_user() { printf '%s' "${SUDO_USER:-${LIVE_USER:-$(logname 2>/dev/null)}}"; }
