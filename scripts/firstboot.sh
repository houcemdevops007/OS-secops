#!/usr/bin/env bash
# =============================================================
#  firstboot.sh — finalisation au 1er démarrage du système INSTALLÉ
#  (ne fait rien en session live)
# =============================================================
set -uo pipefail
grep -qw 'boot=live' /proc/cmdline && exit 0
STATE=/var/lib/devsecos; mkdir -p "$STATE"
[[ -f "$STATE/firstboot.done" ]] && exit 0

# 1. Plus de dépôt « cdrom: » laissé par l'installeur (cassait apt update)
for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list; do
  [[ -f "$f" ]] && sed -i -E 's|^([[:space:]]*deb(-src)?[[:space:]]+cdrom:)|# \1|' "$f"
done
for f in /etc/apt/sources.list.d/*.sources; do
  [[ -f "$f" ]] && grep -q 'cdrom:' "$f" && mv "$f" "$f.disabled"
done
# Dépôts Debian officiels si l'installeur n'en a configuré aucun
if ! grep -rqsE '^[[:space:]]*(deb|URIs:)[[:space:]].*deb\.debian\.org' /etc/apt/sources.list /etc/apt/sources.list.d/; then
  . /etc/os-release
  cat > /etc/apt/sources.list.d/debian.sources <<SRC
Types: deb
URIs: http://deb.debian.org/debian
Suites: ${VERSION_CODENAME} ${VERSION_CODENAME}-updates
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: http://security.debian.org/debian-security
Suites: ${VERSION_CODENAME}-security
Components: main contrib non-free non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
SRC
fi

# 2. Retirer l'installeur du système installé
rm -f /etc/skel/Desktop/install-*.desktop /home/*/Desktop/install-*.desktop
if dpkg -l calamares 2>/dev/null | grep -q '^ii'; then
  DEBIAN_FRONTEND=noninteractive apt-get purge -y -q calamares calamares-settings-debian >/dev/null 2>&1 || true
fi

# 3. Pare-feu : SSH autorisé, UFW actif
if command -v ufw >/dev/null; then
  ufw allow 22/tcp comment 'SSH' >/dev/null 2>&1
  ufw --force enable >/dev/null 2>&1
fi
systemctl enable --now ssh.service >/dev/null 2>&1 || true

touch "$STATE/firstboot.done"
echo "DevSecOS : premier démarrage finalisé"
