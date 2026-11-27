#!/usr/bin/env bash
# build.sh — prépare le profil archiso puis construit l'ISO.
#
# 1. copie profile/ dans build/profile/
# 2. y ajoute la toolbox (toolbox/) et les visuels générés (branding/out/)
# 3. remplace les @VARIABLES@ par les valeurs de distro.conf et branding/colors.env
# 4. vérifie qu'il ne reste aucune variable et que tous les paquets existent
# 5. lance mkarchiso (nécessite root, sur Arch Linux ou dans un conteneur Arch)
#
# Usage : sudo ./build.sh [-w WORK_DIR] [-o OUT_DIR] [--prepare-only] [--fast]
#   --fast : compression zstd niveau 3 (tests locaux, build plus rapide, ISO plus grosse)
set -euo pipefail
shopt -s nullglob

# Tout le script est dans main() : bash le lit entièrement avant de l'exécuter,
# ce qui évite les effets de bord si build.sh est modifié pendant un build.
main() {
    ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
    BUILD_DIR="${ROOT}/build"
    PROFILE="${BUILD_DIR}/profile"
    WORK_DIR="/tmp/archiso-work"
    OUT_DIR="${ROOT}/out"
    PREPARE_ONLY=0
    FAST=0

    die() { printf '\e[31m[build] ERREUR : %s\e[0m\n' "$*" >&2; exit 1; }
    msg() { printf '\e[1m[build]\e[0m %s\n' "$*"; }

    usage() {
        sed -n '2,12s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"
        exit "${1:-0}"
    }

    while (($#)); do
        case "$1" in
            -w) WORK_DIR="${2:?}"; shift 2 ;;
            -o) OUT_DIR="${2:?}"; shift 2 ;;
            --prepare-only) PREPARE_ONLY=1; shift ;;
            --fast) FAST=1; shift ;;
            -h|--help) usage 0 ;;
            *) usage 1 ;;
        esac
    done
    [[ "${OUT_DIR}" == /* ]] || OUT_DIR="${PWD}/${OUT_DIR}"

    # --- 1. Configuration ---------------------------------------------------------
    # shellcheck source=distro.conf
    source "${ROOT}/distro.conf"
    # shellcheck source=branding/colors.env
    source "${ROOT}/branding/colors.env"

    [[ "${DISTRO_ID}" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "DISTRO_ID invalide : ${DISTRO_ID}"
    [[ "${DISTRO_LABEL}" =~ ^[A-Z0-9_]{1,16}$ ]] || die "DISTRO_LABEL invalide (A-Z 0-9 _, 16 max) : ${DISTRO_LABEL}"
    [[ "${LIVE_USER}" =~ ^[a-z_][a-z0-9_-]*$ ]] || die "LIVE_USER invalide : ${LIVE_USER}"
    [[ "${TOOLBOX_CMD}" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "TOOLBOX_CMD invalide : ${TOOLBOX_CMD}"

    # bc_div 0xNN : NN/255 avec 3 décimales, en arithmétique entière (sans bc)
    bc_div() { local n=$(($1)); printf '%d.%03d' $((n * 1000 / 255 / 1000)) $((n * 1000 / 255 % 1000)); }

    # Liste des variables à injecter : toutes celles des deux fichiers de config,
    # plus des dérivées (couleurs sans « # », palette du terminal, date du build).
    mapfile -t VARS < <(grep -hoE '^[A-Z][A-Z0-9_]*=' "${ROOT}/distro.conf" "${ROOT}/branding/colors.env" | tr -d '=')
    for v in "${VARS[@]}"; do
        if [[ "$v" == COLOR_* || "$v" == ANSI_* ]]; then
            [[ "${!v}" =~ ^#[0-9a-fA-F]{6}$ ]] || die "couleur invalide : $v=${!v}"
            hex="${!v#\#}"
            printf -v "${v}_HEX" '%s' "${hex}"
            printf -v "${v}_RGB" '%d;%d;%d' "0x${hex:0:2}" "0x${hex:2:2}" "0x${hex:4:2}"
            # Composantes 0..1 (xfconf, ex. fond du panel)
            printf -v "${v}_RF" '%s' "$(bc_div "0x${hex:0:2}")"
            printf -v "${v}_GF" '%s' "$(bc_div "0x${hex:2:2}")"
            printf -v "${v}_BF" '%s' "$(bc_div "0x${hex:4:2}")"
            VARS+=("${v}_HEX" "${v}_RGB" "${v}_RF" "${v}_GF" "${v}_BF")
        fi
    done
    TERM_PALETTE=""
    for i in {0..15}; do
        c="ANSI_$i"
        TERM_PALETTE+="${!c};"
    done
    TERM_PALETTE="${TERM_PALETTE%;}"
    # shellcheck disable=SC2034 # utilisée via ${!v}
    BUILD_DATE="$(date --utc --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y.%m.%d)"
    VARS+=(TERM_PALETTE BUILD_DATE)

    # --- 2. Copie du profil -------------------------------------------------------
    msg "Préparation du profil dans ${PROFILE}"
    rm -rf -- "${PROFILE}"
    mkdir -p -- "${BUILD_DIR}"
    cp -a -- "${ROOT}/profile" "${PROFILE}"
    AIROOTFS="${PROFILE}/airootfs"

    # --- 3. Toolbox ---------------------------------------------------------------
    if [[ -f "${ROOT}/toolbox/yexo" ]]; then
        install -Dm755 -- "${ROOT}/toolbox/yexo" "${AIROOTFS}/usr/local/bin/${TOOLBOX_CMD}"
        for f in "${ROOT}"/toolbox/lib/*.sh; do
            install -Dm644 -- "$f" "${AIROOTFS}/usr/local/lib/toolbox/${f##*/}"
        done
    fi

    # --- 4. Visuels (générés par branding/generate.py) ----------------------------
    B="${ROOT}/branding/out"
    install_asset() { # install_asset <source relative à branding/out> <destination relative au profil>
        [[ -f "${B}/$1" ]] || die "visuel manquant : branding/out/$1 (lancer python3 branding/generate.py)"
        install -Dm644 -- "${B}/$1" "${PROFILE}/$2"
    }
    if [[ -d "${B}" ]]; then
        install_asset splash-syslinux.png syslinux/splash.png
        for f in "${B}"/grub/*; do
            install_asset "grub/${f##*/}" "grub/themes/distro/${f##*/}"
        done
        for f in "${B}"/wallpaper-*.png; do
            install_asset "${f##*/}" "airootfs/usr/share/backgrounds/distro/${f##*/}"
        done
        for s in 32 48 64 128 256; do
            install_asset "logo-${s}.png" "airootfs/usr/share/icons/hicolor/${s}x${s}/apps/distro-logo.png"
            install_asset "toolbox-${s}.png" "airootfs/usr/share/icons/hicolor/${s}x${s}/apps/distro-toolbox.png"
        done
        install_asset logo-256.png airootfs/usr/share/pixmaps/distro-logo.png
        install_asset ascii-logo.txt airootfs/usr/share/distro/ascii-logo.txt
        install_asset ascii-logo-tty.txt airootfs/usr/share/distro/ascii-logo-tty.txt
    fi

    # --- 5. Configuration lue au runtime sur la clé --------------------------------
    {
        printf '# /etc/distro.conf — généré par build.sh, ne pas modifier à la main\n'
        for v in "${VARS[@]}"; do
            val="${!v}"; val="${val//\\/\\\\}"; val="${val//\"/\\\"}"; val="${val//\$/\\\$}"; val="${val//\`/\\\`}"
            printf '%s="%s"\n' "$v" "$val"
        done
    } >"${AIROOTFS}/etc/distro.conf"

    # Palette des consoles texte (setvtrgb, cf. console-palette.service) :
    # 16 couleurs ANSI de colors.env, la couleur 0 (fond) prenant COLOR_BG.
    {
        for off in 0 2 4; do
            row=()
            for i in {0..15}; do
                c="ANSI_${i}"; hex="${!c#\#}"
                ((i == 0)) && hex="${COLOR_BG#\#}"
                row+=("$((16#${hex:off:2}))")
            done
            (IFS=,; printf '%s\n' "${row[*]}")
        done
    } >"${AIROOTFS}/etc/vtrgb"

    # --- 6. Injection des @VARIABLES@ ---------------------------------------------
    sed_escape() { local s="$1"; s="${s//\\/\\\\}"; s="${s//&/\\&}"; s="${s//|/\\|}"; printf '%s' "$s"; }
    SED_SCRIPT="${BUILD_DIR}/substitute.sed"
    : >"${SED_SCRIPT}"
    for v in "${VARS[@]}"; do
        printf 's|@%s@|%s|g\n' "$v" "$(sed_escape "${!v}")" >>"${SED_SCRIPT}"
    done
    # grep -r ne suit pas les liens symboliques, -I ignore les fichiers binaires
    mapfile -d '' -t FILES < <(grep -rlIZE '@[A-Z][A-Z0-9_]*@' "${PROFILE}" || true)
    ((${#FILES[@]})) && sed -i -f "${SED_SCRIPT}" -- "${FILES[@]}"
    # Liens symboliques dont la cible contient une variable (ex. /etc/localtime)
    while IFS= read -r -d '' link; do
        target="$(readlink -- "${link}")"
        [[ "${target}" =~ @[A-Z][A-Z0-9_]*@ ]] && ln -sfn -- "$(sed -f "${SED_SCRIPT}" <<<"${target}")" "${link}"
    done < <(find "${PROFILE}" -type l -print0)
    msg "${#FILES[@]} fichiers personnalisés pour ${DISTRO_NAME}"

    leftovers="$(grep -rnIE '@[A-Z][A-Z0-9_]*@' "${PROFILE}"; find "${PROFILE}" -type l -lname '*@*@*')" || true
    if [[ -n "${leftovers}" ]]; then
        die "variables non définies dans distro.conf / colors.env :"$'\n'"${leftovers}"
    fi

    # syslinux affiche du CP437 : conversion des menus pour garder les accents
    for f in "${PROFILE}"/syslinux/*.cfg; do
        iconv -f UTF-8 -t CP437//TRANSLIT -o "${f}.cp437" -- "${f}" && mv -- "${f}.cp437" "${f}"
    done

    # --- 7. Vérification des paquets ----------------------------------------------
    mapfile -t PKGS < <(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "${PROFILE}/packages.x86_64")
    if command -v pacman >/dev/null; then
        msg "Vérification des ${#PKGS[@]} paquets dans les dépôts"
        pacman -Sp --noconfirm --config "${PROFILE}/pacman.conf" "${PKGS[@]}" >/dev/null \
            || die "paquet introuvable dans les dépôts (voir ci-dessus)"
    else
        msg "pacman absent : vérification des paquets ignorée"
    fi

    ((PREPARE_ONLY)) && { msg "Profil prêt (--prepare-only)"; exit 0; }

    # --- 8. Construction de l'ISO -------------------------------------------------
    if ((FAST)); then
        msg "Mode --fast : squashfs en zstd niveau 3"
        sed -i "s/^airootfs_image_tool_options=.*/airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '3' '-b' '256K')/" \
            "${PROFILE}/profiledef.sh"
    fi
    ((EUID == 0)) || die "mkarchiso doit être lancé en root (sudo ./build.sh)"
    command -v mkarchiso >/dev/null || die "mkarchiso introuvable (pacman -S archiso)"
    rm -rf -- "${WORK_DIR}"
    mkdir -p -- "${OUT_DIR}"
    mkarchiso -v -w "${WORK_DIR}" -o "${OUT_DIR}" "${PROFILE}"

    cd -- "${OUT_DIR}"
    for iso in "${DISTRO_ID}"-*.iso; do
        sha256sum -- "${iso}" >"${iso}.sha256"
        msg "ISO : ${OUT_DIR}/${iso} ($(du -h -- "${iso}" | cut -f1))"
    done
}

main "$@"
