# DevSecOS — environnement shell commun
alias k='kubectl'
alias kx='kubectx'
alias kn='kubens'
alias tf='terraform'
alias d='docker'
alias dc='docker compose'
alias ll='ls -alF --color=auto'
command -v kubectl >/dev/null 2>&1 && [ -n "$BASH_VERSION" ] && complete -o default -F __start_kubectl k 2>/dev/null
export EDITOR=vim
export KUBE_EDITOR=vim
# Ne pas enregistrer dans l'historique les commandes préfixées d'un espace (secrets)
export HISTCONTROL=ignoreboth
export HISTTIMEFORMAT='%F %T '
