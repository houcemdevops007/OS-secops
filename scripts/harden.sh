#!/usr/bin/env bash
# =============================================================
#  harden.sh — durcissement DevSecOS (inspiré CIS / ANSSI)
#
#  Usage : sudo ./harden.sh [desktop|server] [--strict]
#
#  Niveau "baseline" (appliqué dans l'ISO) :
#    sysctl, SSH, pare-feu UFW, fail2ban, auditd, MAJ de sécu auto,
#    modules noyau inutiles bloqués, core dumps off, journald persistant
#  Niveau "--strict" (à lancer APRÈS installation, une fois ta clé SSH posée) :
#    SSH par clé uniquement, politique de mots de passe, AIDE initialisé,
#    umask 027, comptes système verrouillés
# =============================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"
[[ $EUID -eq 0 ]] || { err "Lance ce script en root (sudo)."; exit 1; }

PROFILE="${1:-$(cat "$SCRIPT_DIR/PROFILE" 2>/dev/null || echo server)}"
STRICT_MODE=0; [[ "${2:-}" == "--strict" || "${1:-}" == "--strict" ]] && STRICT_MODE=1
[[ "$PROFILE" == "--strict" ]] && PROFILE="$(cat "$SCRIPT_DIR/PROFILE" 2>/dev/null || echo server)"

# ---------------- BASELINE ----------------
log "Durcissement baseline ($PROFILE)"

# 1. Noyau / réseau
cat > /etc/sysctl.d/90-devsecos.conf <<'EOF'
# --- DevSecOS : durcissement noyau ---
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.yama.ptrace_scope = 1
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
kernel.kexec_load_disabled = 1
kernel.sysrq = 0
fs.suid_dumpable = 0
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
fs.protected_fifos = 2
fs.protected_regular = 2
# --- Réseau (ip_forward laissé à Docker/Kubernetes) ---
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv6.conf.all.accept_source_route = 0
net.ipv4.conf.all.log_martians = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.tcp_syncookies = 1
EOF

# 2. Modules noyau rarement utiles (surface d'attaque)
install -d /etc/modprobe.d
cat > /etc/modprobe.d/90-devsecos-blacklist.conf <<'EOF'
install cramfs /bin/false
install freevxfs /bin/false
install jffs2 /bin/false
install hfs /bin/false
install hfsplus /bin/false
install dccp /bin/false
install sctp /bin/false
install rds /bin/false
install tipc /bin/false
EOF

# 3. Core dumps désactivés
install -d /etc/security/limits.d /etc/systemd/coredump.conf.d
echo "* hard core 0" > /etc/security/limits.d/90-devsecos-core.conf
printf '[Coredump]\nStorage=none\nProcessSizeMax=0\n' > /etc/systemd/coredump.conf.d/90-devsecos.conf

# 4. Journald persistant (traçabilité)
install -d /etc/systemd/journald.conf.d /var/log/journal
printf '[Journal]\nStorage=persistent\nCompress=yes\nSystemMaxUse=1G\n' > /etc/systemd/journald.conf.d/90-devsecos.conf

# 5. SSH
install -d /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/90-devsecos.conf <<'EOF'
# --- DevSecOS : SSH baseline (voir harden.sh --strict pour clé uniquement) ---
PermitRootLogin no
MaxAuthTries 3
LoginGraceTime 30
MaxSessions 5
X11Forwarding no
PermitEmptyPasswords no
KbdInteractiveAuthentication no
ClientAliveInterval 300
ClientAliveCountMax 2
Banner /etc/issue.net
EOF
if [[ "$PROFILE" == "desktop" ]]; then
  # Sur un poste de travail, SSH entrant est désactivé par défaut
  systemctl disable ssh.service >/dev/null 2>&1 || true
fi

# 6. Pare-feu UFW (deny entrant, SSH autorisé sur le serveur)
if command -v ufw >/dev/null; then
  sed -i 's/^IPV6=.*/IPV6=yes/' /etc/default/ufw
  sed -i 's/^DEFAULT_INPUT_POLICY=.*/DEFAULT_INPUT_POLICY="DROP"/' /etc/default/ufw
  sed -i 's/^DEFAULT_OUTPUT_POLICY=.*/DEFAULT_OUTPUT_POLICY="ACCEPT"/' /etc/default/ufw
  [[ "$PROFILE" == "server" ]] && { ufw allow 22/tcp comment 'SSH' >/dev/null 2>&1 || warn "ufw allow ssh (sera réessayé au boot)"; }
  sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf
  systemctl enable ufw.service >/dev/null 2>&1 || true
fi
# Filet de sécurité : la règle SSH est (ré)appliquée au premier boot côté serveur
if [[ "$PROFILE" == "server" ]]; then
  cat > /etc/systemd/system/devsecos-firstboot.service <<'EOF'
[Unit]
Description=DevSecOS - configuration au premier démarrage
After=network-online.target ufw.service
ConditionPathExists=!/var/lib/devsecos/firstboot.done

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'ufw allow 22/tcp comment SSH; ufw --force enable; mkdir -p /var/lib/devsecos; touch /var/lib/devsecos/firstboot.done'

[Install]
WantedBy=multi-user.target
EOF
  systemctl enable devsecos-firstboot.service >/dev/null 2>&1 || true
fi

# 7. Fail2ban
install -d /etc/fail2ban/jail.d
cat > /etc/fail2ban/jail.d/90-devsecos.local <<'EOF'
[DEFAULT]
backend = systemd
bantime = 1h
findtime = 10m
maxretry = 5
banaction = ufw

[sshd]
enabled = true
EOF
systemctl enable fail2ban.service >/dev/null 2>&1 || true

# 8. Auditd — règles essentielles
install -d /etc/audit/rules.d
cat > /etc/audit/rules.d/90-devsecos.rules <<'EOF'
## DevSecOS — règles d'audit
-D
-b 8192
-f 1
# Identités et authentification
-w /etc/passwd -p wa -k identity
-w /etc/group -p wa -k identity
-w /etc/shadow -p wa -k identity
-w /etc/gshadow -p wa -k identity
-w /etc/sudoers -p wa -k sudoers
-w /etc/sudoers.d/ -p wa -k sudoers
-w /etc/ssh/sshd_config -p wa -k sshd
-w /etc/ssh/sshd_config.d/ -p wa -k sshd
# Élévation de privilèges
-w /usr/bin/sudo -p x -k priv_esc
-w /usr/bin/su -p x -k priv_esc
-a always,exit -F arch=b64 -S execve -C uid!=euid -F euid=0 -k setuid_exec
# Modules noyau
-a always,exit -F arch=b64 -S init_module,finit_module,delete_module -k modules
# Heure système
-a always,exit -F arch=b64 -S adjtimex,settimeofday,clock_settime -k time_change
# Conteneurs
-w /usr/bin/docker -p x -k docker
-w /etc/docker/ -p wa -k docker
-w /var/lib/docker/ -p wa -k docker
# Tâches planifiées
-w /etc/crontab -p wa -k cron
-w /etc/cron.d/ -p wa -k cron
-w /var/spool/cron/ -p wa -k cron
EOF
systemctl enable auditd.service >/dev/null 2>&1 || true

# 9. Mises à jour de sécurité automatiques
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF

# 10. Docker : options sûres par défaut
install -d /etc/docker
[[ -f /etc/docker/daemon.json ]] || cat > /etc/docker/daemon.json <<'EOF'
{
  "live-restore": true,
  "no-new-privileges": true,
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
EOF

# 11. Bannière légale
cat > /etc/issue.net <<'EOF'
*****************************************************************
*  Système privé. Accès réservé aux personnes autorisées.       *
*  Toute activité est journalisée et peut être auditée.         *
*****************************************************************
EOF

# 12. AppArmor actif
systemctl enable apparmor.service >/dev/null 2>&1 || true

ok "Baseline appliquée"

# ---------------- STRICT ----------------
if [[ "$STRICT_MODE" == "1" ]]; then
  log "Durcissement strict"

  # SSH : clé uniquement — refuse si aucun utilisateur n'a de clé autorisée
  if compgen -G "/home/*/.ssh/authorized_keys" >/dev/null; then
    cat > /etc/ssh/sshd_config.d/95-devsecos-strict.conf <<'EOF'
PasswordAuthentication no
AuthenticationMethods publickey
AllowAgentForwarding no
AllowTcpForwarding local
EOF
    ok "SSH : authentification par clé uniquement"
  else
    warn "Aucune ~/.ssh/authorized_keys trouvée : SSH par mot de passe conservé (pose ta clé puis relance)"
  fi

  # Politique de mots de passe
  install -d /etc/security/pwquality.conf.d
  cat > /etc/security/pwquality.conf.d/90-devsecos.conf <<'EOF'
minlen = 14
minclass = 3
maxrepeat = 3
dictcheck = 1
usercheck = 1
enforce_for_root
EOF
  sed -i 's/^PASS_MAX_DAYS.*/PASS_MAX_DAYS   365/; s/^PASS_MIN_DAYS.*/PASS_MIN_DAYS   1/; s/^UMASK.*/UMASK           027/' /etc/login.defs

  # Comptes système sans shell
  awk -F: '($3<1000 && $1!="root" && $7!~/(nologin|false)$/){print $1}' /etc/passwd \
    | while read -r u; do usermod -s /usr/sbin/nologin "$u" && log "shell désactivé : $u"; done

  # Base d'intégrité AIDE
  if command -v aideinit >/dev/null; then
    log "Initialisation de la base AIDE (quelques minutes)…"
    aideinit -y -f >/dev/null 2>&1 && ok "AIDE initialisé" || warn "AIDE : échec d'initialisation"
  fi
  command -v rkhunter >/dev/null && rkhunter --propupd >/dev/null 2>&1

  systemctl reload ssh >/dev/null 2>&1 || true
  ok "Strict appliqué — audit conseillé : sudo lynis audit system"
fi

# Applique sysctl si on n'est pas dans un chroot de build
if [[ -d /run/systemd/system ]]; then sysctl --system >/dev/null 2>&1 || true; fi
exit 0
