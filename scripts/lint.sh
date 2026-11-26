#!/usr/bin/env bash
# scripts/lint.sh — vérifications statiques (lancées en CI et en local) :
# analyse shellcheck de tous les scripts, validité des XML, préparation du profil.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

status=0
fail() { printf '\e[31m✗ %s\e[0m\n' "$*" >&2; status=1; }
ok() { printf '\e[32m✓\e[0m %s\n' "$*"; }

# --- Scripts shell : fichiers *.sh + fichiers avec un shebang sh/bash ---------
mapfile -t scripts < <(
    {
        git ls-files -co --exclude-standard '*.sh' '*.bashrc' '*.bash_profile' 'toolbox/yexo'
        git ls-files -co --exclude-standard -z | xargs -0 grep -lIE '^#!(/usr)?/bin/(env )?(ba)?sh' 2>/dev/null || true
    } | sort -u | while read -r f; do [[ -f "$f" && ! -L "$f" ]] && printf '%s\n' "$f"; done
)
if shellcheck --version >/dev/null 2>&1; then
    if shellcheck -x -P SCRIPTDIR -S style "${scripts[@]}"; then
        ok "shellcheck : ${#scripts[@]} scripts sans avertissement"
    else
        fail "shellcheck"
    fi
else
    fail "shellcheck n'est pas installé"
fi

# --- XML ----------------------------------------------------------------------
mapfile -t xmls < <(git ls-files -co --exclude-standard '*.xml')
if ((${#xmls[@]})); then
    if xmllint --noout "${xmls[@]}"; then ok "xmllint : ${#xmls[@]} fichiers XML valides"; else fail "xmllint"; fi
fi

# --- Thème dialog : chaque clé doit exister (sinon dialog refuse de démarrer) ---
rc_file=profile/airootfs/usr/share/distro/dialogrc
if command -v dialog >/dev/null; then
    ref="$(mktemp)"
    dialog --create-rc "${ref}"
    bad="$(grep -vE '^[[:space:]]*(#|$)' "${rc_file}" | cut -d= -f1 | tr -d ' ' \
        | grep -vxFf <(grep -vE '^[[:space:]]*(#|$)' "${ref}" | cut -d= -f1 | tr -d ' ') || true)"
    rm -f -- "${ref}"
    if [[ -z "${bad}" ]]; then ok "dialogrc : toutes les clés sont valides"; else fail "dialogrc : clés inconnues : ${bad}"; fi
else
    fail "dialog n'est pas installé (vérification du dialogrc impossible)"
fi

# --- Profil : toutes les @VARIABLES@ doivent être définies ----------------------
if ./build.sh --prepare-only >/dev/null; then ok "build.sh --prepare-only"; else fail "build.sh --prepare-only"; fi

exit "${status}"
