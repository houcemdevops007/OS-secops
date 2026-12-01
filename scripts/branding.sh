#!/usr/bin/env bash
# =============================================================
#  branding.sh — identité visuelle DevSecOS (nom, motd, GRUB, bureau)
#  On garde ID=debian et VERSION_CODENAME pour rester compatible
#  avec tous les dépôts et scripts tiers.
# =============================================================
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"
if [[ -f "$SCRIPT_DIR/os.conf" ]]; then CONF="$SCRIPT_DIR/os.conf"; else CONF="$SCRIPT_DIR/../os.conf"; fi
# shellcheck source=../os.conf
source "$CONF"
PROFILE="${1:-$(cat "$SCRIPT_DIR/PROFILE" 2>/dev/null || echo server)}"

# 1. os-release (dpkg-divert : les mises à jour de base-files ne l'écraseront pas)
if ! dpkg-divert --list /usr/lib/os-release | grep -q devsecos; then
  dpkg-divert --package devsecos --no-rename --add --divert /usr/lib/os-release.debian /usr/lib/os-release
  cp -a /usr/lib/os-release /usr/lib/os-release.debian
fi
BASE_LABEL="$(. /usr/lib/os-release.debian && echo "${NAME%% *} ${VERSION_ID:-}")"   # ex. "Debian 13"
sed -e "s|^PRETTY_NAME=.*|PRETTY_NAME=\"${OS_NAME} ${OS_VERSION} ${PROFILE^} (${BASE_LABEL})\"|" \
    -e "s|^NAME=.*|NAME=\"${OS_NAME}\"|" \
    -e "s|^HOME_URL=.*|HOME_URL=\"${OS_URL}\"|" \
    /usr/lib/os-release.debian > /usr/lib/os-release
cat >> /usr/lib/os-release <<EOF
VARIANT="${PROFILE^}"
VARIANT_ID=${PROFILE}
DEVSECOS_VERSION="${OS_VERSION}"
DEVSECOS_CODENAME="${OS_CODENAME}"
EOF
ln -sf ../usr/lib/os-release /etc/os-release
printf '%s %s (%s) — %s\n' "$OS_NAME" "$OS_VERSION" "$OS_CODENAME" "$PROFILE" > /etc/devsecos-release

# 2. Console : /etc/issue + motd dynamique
printf '%s %s %s \\n \\l\n\n' "$OS_NAME" "$OS_VERSION" "${PROFILE^}" > /etc/issue
: > /etc/motd
cat > /etc/update-motd.d/05-devsecos <<EOF
#!/bin/sh
cat <<'BANNER'
  ____             ____            ___  ____
 |  _ \\  _____   _/ ___|  ___  ___ / _ \\/ ___|
 | | | |/ _ \\ \\ / \\___ \\ / _ \\/ __| | | \\___ \\
 | |_| |  __/\\ V / ___) |  __/ (__| |_| |___) |
 |____/ \\___| \\_/ |____/ \\___|\\___|\\___/|____/
BANNER
echo "  ${OS_NAME} ${OS_VERSION} « ${OS_CODENAME} » — ${PROFILE}"
echo "  devsecos-check    : état des outils"
echo "  devsecos-update   : mise à jour des outils DevSecOps"
echo "  devsecos-harden   : durcissement (--strict après install)"
echo
EOF
chmod 0755 /etc/update-motd.d/05-devsecos

# 3. GRUB du système installé
install -d /etc/default/grub.d
echo "GRUB_DISTRIBUTOR=\"${OS_NAME}\"" > /etc/default/grub.d/90-devsecos.cfg

# 4. Commandes utilitaires
ln -sf "$SCRIPT_DIR/devsecos-check.sh" /usr/local/bin/devsecos-check
ln -sf "$SCRIPT_DIR/harden.sh" /usr/local/bin/devsecos-harden
cat > /usr/local/bin/devsecos-update <<EOF
#!/bin/sh
exec sudo "$SCRIPT_DIR/install-devsecops-tools.sh" "\$@"
EOF
chmod 0755 /usr/local/bin/devsecos-update

# 5. Thème graphique (desktop) : fond d'écran, GRUB installé, Plymouth
if [[ "$PROFILE" == "desktop" ]]; then
  T=/usr/share/backgrounds/devsecos
  # Fond d'écran par défaut (alternative Debian lue par XFCE)
  if [[ -f "$T/wallpaper.png" ]]; then
    update-alternatives --install /usr/share/images/desktop-base/desktop-background \
      desktop-background "$T/wallpaper.png" 90
    update-alternatives --set desktop-background "$T/wallpaper.png"
  fi
  # Menu GRUB du système installé + démarrage graphique
  if [[ -f "$T/grub.png" ]]; then
    {
      echo "GRUB_BACKGROUND=\"$T/grub.png\""
      echo "GRUB_GFXMODE=auto"
      echo "GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash\""
    } >> /etc/default/grub.d/90-devsecos.cfg
  fi
  # Animation de démarrage Plymouth
  if command -v plymouth-set-default-theme >/dev/null && [[ -d /usr/share/plymouth/themes/devsecos ]]; then
    plymouth-set-default-theme devsecos
    for k in /boot/vmlinuz-*; do
      [[ -e "$k" ]] && update-initramfs -u -k "${k#/boot/vmlinuz-}"
    done
    ok "Plymouth : thème devsecos actif"
  fi
fi

# 7. Installeur graphique Calamares (desktop)
if [[ "$PROFILE" == "desktop" && -d /etc/calamares && -d "$SCRIPT_DIR/calamares" ]]; then
  install -d /etc/calamares/branding/devsecos /etc/calamares/modules
  cp -a "$SCRIPT_DIR/calamares/branding/devsecos/." /etc/calamares/branding/devsecos/
  cp "$SCRIPT_DIR"/calamares/modules/*.conf /etc/calamares/modules/
  [[ -f /etc/calamares/settings.conf ]] && sed -i -E 's/^([[:space:]]*branding:[[:space:]]*).*/\1devsecos/' /etc/calamares/settings.conf
  # Lanceur « Installer DevSecOS » (menu + bureau de la session live)
  L=/usr/share/applications/install-debian.desktop
  if [[ -f "$L" ]]; then
    sed -i -e 's/^Name=.*/Name=Installer DevSecOS/' -e 's/^GenericName=.*/GenericName=Installeur/' \
           -e 's/^Comment=.*/Comment=Installer DevSecOS sur le disque/' -e '/^\(Name\|GenericName\|Comment\)\[/d' \
           -e 's|^Icon=.*|Icon=/etc/calamares/branding/devsecos/logo.png|' "$L"
    install -d /etc/skel/Desktop
    install -m 0755 "$L" /etc/skel/Desktop/install-devsecos.desktop
  fi
  ok "Calamares : branding DevSecOS"
fi

# 6. Groupes utiles pour l'utilisateur live / futurs utilisateurs
groupadd -f docker
[[ "$PROFILE" == "desktop" ]] && groupadd -f wireshark
ok "Branding ${OS_NAME} appliqué"
exit 0
