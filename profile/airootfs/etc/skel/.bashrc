# shellcheck shell=bash
# ~/.bashrc — shell interactif de l'utilisateur live

# Shell non interactif : rien à faire
[[ $- != *i* ]] && return

alias ls='ls --color=auto'
alias ll='ls -lh'
alias la='ls -lhA'
alias grep='grep --color=auto'
alias ip='ip -color=auto'

# Prompt : utilisateur@machine en rouge, dossier courant en gris
PS1='\[\e[38;2;@COLOR_ACCENT_RGB@m\]\u@\h\[\e[0m\] \[\e[38;2;@COLOR_MUTED_RGB@m\]\w\[\e[0m\] \$ '

# fastfetch à l'ouverture de chaque terminal (une seule fois par fenêtre)
if [[ -z "${FASTFETCH_SHOWN:-}" ]] && command -v fastfetch >/dev/null; then
    export FASTFETCH_SHOWN=1
    if [[ "${TERM}" == linux ]]; then
        # Console texte : logo sans traits doubles (absents de la police Terminus)
        fastfetch --logo-type file --logo /usr/share/distro/ascii-logo-tty.txt
    else
        fastfetch
    fi
    printf '  Toolbox de dépannage : tapez \e[1;38;2;@COLOR_ACCENT_RGB@m%s\e[0m\n\n' "@TOOLBOX_CMD@"
fi
