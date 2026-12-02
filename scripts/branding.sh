#!/usr/bin/env bash
# =============================================================
#  branding.sh — identité DevSecOS (nom, motd, GRUB, GNOME, GDM,
#  Plymouth, Calamares). On garde ID=debian et VERSION_CODENAME
#  pour rester compatible avec tous les dépôts et scripts tiers.
#  Chaque étape est vérifiée : le script échoue (code 1) si une
#  étape importante rate, pour que le build ne passe pas en silence.
# =============================================================
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"
if [[ -f "$SCRIPT_DIR/os.conf" ]]; then CONF="$SCRIPT_DIR/os.conf"; else CONF="$SCRIPT_DIR/../os.conf"; fi
# shellcheck source=../os.conf
source "$CONF"
PROFILE="${1:-$(cat "$SCRIPT_DIR/PROFILE" 2>/dev/null || echo server)}"

FAILS=()
step_ok()   { ok "$1"; }
step_fail() { err "$1"; FAILS+=("$1"); }
check()     { local msg="$1"; shift; if "$@"; then step_ok "$msg"; else step_fail "$msg"; fi; }

# ---------- 1. os-release (dpkg-divert : base-files ne l'écrasera pas) ----------
set_os_release() {
  if ! dpkg-divert --list /usr/lib/os-release | grep -q devsecos; then
    dpkg-divert --package devsecos --no-rename --add --divert /usr/lib/os-release.debian /usr/lib/os-release || return 1
    cp -a /usr/lib/os-release /usr/lib/os-release.debian || return 1
  fi
  local base
  base="$(. /usr/lib/os-release.debian && echo "${NAME%% *} ${VERSION_ID:-}")"
  sed -e "s|^PRETTY_NAME=.*|PRETTY_NAME=\"${OS_NAME} ${OS_VERSION} ${PROFILE^} (${base})\"|" \
      -e "s|^NAME=.*|NAME=\"${OS_NAME}\"|" \
      -e "s|^HOME_URL=.*|HOME_URL=\"${OS_URL}\"|" \
      /usr/lib/os-release.debian > /usr/lib/os-release || return 1
  cat >> /usr/lib/os-release <<EOF
VARIANT="${PROFILE^}"
VARIANT_ID=${PROFILE}
DEVSECOS_VERSION="${OS_VERSION}"
DEVSECOS_CODENAME="${OS_CODENAME}"
EOF
  ln -sf ../usr/lib/os-release /etc/os-release
  printf '%s %s (%s) — %s\n' "$OS_NAME" "$OS_VERSION" "$OS_CODENAME" "$PROFILE" > /etc/devsecos-release
}
check "os-release" set_os_release

# ---------- 2. Console : /etc/issue + motd ----------
set_motd() {
  printf '%s %s %s \\n \\l\n\n' "$OS_NAME" "$OS_VERSION" "${PROFILE^}" > /etc/issue
  : > /etc/motd
  install -d /etc/update-motd.d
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
}
check "motd / issue" set_motd

# ---------- 3. GRUB du système installé ----------
set_grub() {
  install -d /etc/default/grub.d
  {
    echo "GRUB_DISTRIBUTOR=\"${OS_NAME}\""
    if [[ "$PROFILE" == "desktop" && -f /usr/share/backgrounds/devsecos/grub.png ]]; then
      echo "GRUB_BACKGROUND=\"/usr/share/backgrounds/devsecos/grub.png\""
      echo "GRUB_GFXMODE=auto"
      echo "GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash\""
    fi
  } > /etc/default/grub.d/90-devsecos.cfg
}
check "GRUB (installé)" set_grub

# ---------- 4. Commandes utilitaires ----------
set_commands() {
  ln -sf "$SCRIPT_DIR/devsecos-check.sh" /usr/local/bin/devsecos-check &&
  ln -sf "$SCRIPT_DIR/harden.sh" /usr/local/bin/devsecos-harden &&
  printf '#!/bin/sh\nexec sudo "%s/install-devsecops-tools.sh" "$@"\n' "$SCRIPT_DIR" > /usr/local/bin/devsecos-update &&
  chmod 0755 /usr/local/bin/devsecos-update
}
check "commandes devsecos-*" set_commands

# ---------- 4b. Clavier AZERTY + français par défaut (console, X11/Wayland, installé) ----------
set_keyboard() {
  cat > /etc/default/keyboard <<'EOF'
XKBMODEL="pc105"
XKBLAYOUT="fr"
XKBVARIANT=""
XKBOPTIONS=""
BACKSPACE="guess"
EOF
  echo 'keyboard-configuration keyboard-configuration/layoutcode string fr' | debconf-set-selections
  sed -i 's/^# *fr_FR.UTF-8 UTF-8/fr_FR.UTF-8 UTF-8/' /etc/locale.gen 2>/dev/null
  grep -q '^fr_FR.UTF-8 UTF-8' /etc/locale.gen || echo 'fr_FR.UTF-8 UTF-8' >> /etc/locale.gen
  locale-gen >/dev/null 2>&1
  printf 'LANG=fr_FR.UTF-8\n' > /etc/default/locale
}
check "clavier AZERTY + locale fr_FR" set_keyboard

# ---------- 5. Groupes ----------
groupadd -f -r docker      # -r : groupe système (GID < 1000), sinon le compte live ne peut pas être créé
[[ "$PROFILE" == "desktop" ]] && groupadd -f -r wireshark

# ---------- 6. Service de premier démarrage ----------
check "service devsecos-firstboot" systemctl enable devsecos-firstboot.service

# ============================ DESKTOP ============================
if [[ "$PROFILE" == "desktop" ]]; then

  # 7. GNOME : fond d'écran, thème sombre vert, dock, favoris
  set_gnome() {
    [[ -f /usr/share/glib-2.0/schemas/99_devsecos.gschema.override ]] || return 1
    # Active les extensions réellement installées (l'UUID dépend du paquet Debian)
    local uuids=() e
    for e in /usr/share/gnome-shell/extensions/*; do
      [[ -d "$e" ]] || continue
      case "$(basename "$e")" in
        *dash-to-dock*|*appindicator*) uuids+=("'$(basename "$e")'") ;;
      esac
    done
    if ((${#uuids[@]})); then
      local IFS=,
      printf '[org.gnome.shell]\nenabled-extensions=[%s]\n' "${uuids[*]}" \
        > /usr/share/glib-2.0/schemas/99_devsecos-extensions.gschema.override
      log "Extensions GNOME activées : ${uuids[*]}"
    fi
    glib-compile-schemas /usr/share/glib-2.0/schemas/ 2>&1 | grep -v '^$' || true
    [[ -s /usr/share/glib-2.0/schemas/gschemas.compiled ]]
  }
  check "GNOME : réglages par défaut (fond, sombre, dock)" set_gnome

  # 8. GDM : logo + image de fond de l'écran de connexion
  set_gdm() {
    install -m 0644 "$SCRIPT_DIR/calamares/branding/devsecos/logo.png" /usr/share/pixmaps/devsecos-logo.png &&
    dconf update &&
    "$SCRIPT_DIR/gdm-background.sh" /usr/share/backgrounds/devsecos/login.png
  }
  check "GDM : écran de connexion" set_gdm

  # 9. Plymouth (animation de démarrage)
  set_plymouth() {
    command -v plymouth-set-default-theme >/dev/null || return 1
    plymouth-set-default-theme devsecos || return 1
    local k rc=0
    for k in /boot/vmlinuz-*; do
      [[ -e "$k" ]] && { update-initramfs -u -k "${k#/boot/vmlinuz-}" || rc=1; }
    done
    return $rc
  }
  check "Plymouth : thème devsecos" set_plymouth

  # 10. Calamares (installeur graphique)
  set_calamares() {
    [[ -d /etc/calamares ]] || { err "/etc/calamares absent (paquet calamares-settings-debian ?)"; return 1; }
    install -d /etc/calamares/branding/devsecos /etc/calamares/modules
    cp -a "$SCRIPT_DIR/calamares/branding/devsecos/." /etc/calamares/branding/devsecos/ || return 1
    cp "$SCRIPT_DIR"/calamares/modules/*.conf /etc/calamares/modules/ || return 1
    sed -i -E 's/^([[:space:]]*branding:[[:space:]]*).*/\1devsecos/' /etc/calamares/settings.conf || return 1
    grep -qE '^[[:space:]]*branding:[[:space:]]*devsecos' /etc/calamares/settings.conf || return 1
    # Lanceur(s) « Install Debian » → « Installer DevSecOS »
    local L found=0
    for L in /usr/share/applications/*install-debian*.desktop /usr/share/applications/calamares*.desktop; do
      [[ -f "$L" ]] || continue
      found=1
      sed -i -e 's/^Name=.*/Name=Installer DevSecOS/' -e 's/^GenericName=.*/GenericName=Installeur/' \
             -e 's/^Comment=.*/Comment=Installer DevSecOS sur le disque/' -e '/^\(Name\|GenericName\|Comment\)\[/d' \
             -e 's|^Icon=.*|Icon=/etc/calamares/branding/devsecos/logo.png|' "$L"
    done
    (( found )) || warn "Aucun lanceur Calamares trouvé dans /usr/share/applications"
    # Icône posée sur le bureau live par calamares-settings-debian : même renommage
    local S
    for S in $(grep -rl 'install-debian\|calamares' /etc/skel /usr/share/calamares 2>/dev/null | grep '\.desktop$' || true); do
      sed -i -e 's/^Name=.*/Name=Installer DevSecOS/' -e '/^Name\[/d' \
             -e 's|^Icon=.*|Icon=/etc/calamares/branding/devsecos/logo.png|' "$S"
    done
    return 0
  }
  check "Calamares : branding DevSecOS" set_calamares
fi

if ((${#FAILS[@]})); then
  err "Branding : ${#FAILS[@]} étape(s) en échec : ${FAILS[*]}"
  exit 1
fi
ok "Branding ${OS_NAME} appliqué"
exit 0
