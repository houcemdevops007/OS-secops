#!/usr/bin/env bash
# =============================================================
#  build.sh — construit l'ISO DevSecOS (desktop ou server)
#  Usage : sudo ./build.sh desktop|server [--clean]
#  Prérequis : hôte Debian/Ubuntu avec live-build, debootstrap
# =============================================================
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE="${1:-}"
CLEAN="${2:-}"

usage() { echo "Usage : sudo $0 desktop|server [--clean]"; exit 1; }
[[ "$PROFILE" == "desktop" || "$PROFILE" == "server" ]] || usage
[[ $EUID -eq 0 ]] || { echo "❌ Lance ce script en root (sudo)."; exit 1; }
command -v lb >/dev/null || { echo "❌ live-build absent : apt install live-build debootstrap"; exit 1; }

# shellcheck source=os.conf
source "$ROOT_DIR/os.conf"

BUILD_DIR="$ROOT_DIR/build/$PROFILE"

# Espace disque : un build consomme ~10 Go (server) à ~20 Go (desktop)
NEED_GB=$([[ "$PROFILE" == "desktop" ]] && echo 20 || echo 12)
FREE_GB=$(( $(df --output=avail -k "$ROOT_DIR" | tail -1) / 1024 / 1024 ))
if (( FREE_GB < NEED_GB )); then
  echo "❌ Espace libre insuffisant : ${FREE_GB} Go disponibles, ${NEED_GB} Go nécessaires."
  echo "   Libère de la place : make clean-build  (supprime les builds, garde les ISO dans out/)"
  exit 1
fi
OUT_DIR="$ROOT_DIR/out"
mkdir -p "$BUILD_DIR" "$OUT_DIR"

if [[ "$CLEAN" == "--clean" ]]; then
  echo "🧹 Nettoyage de $BUILD_DIR"
  (cd "$BUILD_DIR" && lb clean --purge) || true
  rm -rf "${BUILD_DIR:?}/config"
fi

cd "$BUILD_DIR"

# ---------- Options spécifiques au profil ----------
if [[ "$PROFILE" == "desktop" ]]; then
  DI_GUI="true"
  BOOT_EXTRA="quiet splash"
  LIVE_GROUPS="audio cdrom dip floppy video plugdev netdev sudo docker wireshark"
else
  DI_GUI="false"
  BOOT_EXTRA="quiet"
  LIVE_GROUPS="sudo docker adm"
fi

echo "⚙️  Configuration live-build ($OS_NAME $OS_VERSION — $PROFILE — Debian $DEBIAN_SUITE/$ARCH)"
lb config \
  --mode debian \
  --distribution "$DEBIAN_SUITE" \
  --architectures "$ARCH" \
  --archive-areas "main contrib non-free non-free-firmware" \
  --mirror-bootstrap "$MIRROR" \
  --mirror-chroot "$MIRROR" \
  --mirror-binary "$MIRROR" \
  --security true \
  --updates true \
  --apt-recommends true \
  --firmware-chroot true \
  --firmware-binary true \
  --binary-images iso-hybrid \
  --bootloaders "grub-efi,syslinux" \
  --debian-installer live \
  --debian-installer-gui "$DI_GUI" \
  --memtest none \
  --apt-indices false \
  --iso-application "$OS_NAME" \
  --iso-publisher "$OS_MAINTAINER" \
  --iso-volume "${OS_SLUG^^}_${PROFILE^^}" \
  --image-name "${OS_SLUG}-${OS_VERSION}-${PROFILE}" \
  --bootappend-live "boot=live components ${BOOT_EXTRA} hostname=${OS_SLUG}-${PROFILE} username=${LIVE_USER} locales=${LOCALE} keyboard-layouts=${KEYBOARD} timezone=${TIMEZONE}"

# ---------- Injection des fichiers communs + profil ----------
echo "📦 Copie des listes de paquets, hooks et fichiers"
# Listes de paquets
cp "$ROOT_DIR"/common/package-lists/*.list.chroot  config/package-lists/
compgen -G "$ROOT_DIR/profiles/$PROFILE/package-lists/*.list.chroot" >/dev/null \
  && cp "$ROOT_DIR"/profiles/"$PROFILE"/package-lists/*.list.chroot config/package-lists/

# Arborescences copiées telles quelles dans le système
# (un dossier vide n'est pas versionné par git : on ignore ceux qui manquent)
for d in "$ROOT_DIR/common/includes.chroot" "$ROOT_DIR/profiles/$PROFILE/includes.chroot"; do
  [[ -d "$d" ]] && cp -a "$d/." config/includes.chroot/
done

# Scripts DevSecOS installés dans l'image (réutilisables après install)
install -d config/includes.chroot/usr/local/lib/devsecos
install -m 0755 "$ROOT_DIR"/scripts/*.sh config/includes.chroot/usr/local/lib/devsecos/
install -m 0644 "$ROOT_DIR"/os.conf config/includes.chroot/usr/local/lib/devsecos/os.conf
install -d config/includes.chroot/usr/local/lib/devsecos/packages
install -m 0644 "$ROOT_DIR"/packages/*.optional config/includes.chroot/usr/local/lib/devsecos/packages/
echo "$PROFILE" > config/includes.chroot/usr/local/lib/devsecos/PROFILE

# ---------- Menu de boot de l'ISO ----------
rm -rf config/bootloaders && install -d config/bootloaders
cp -a /usr/share/live/build/bootloaders/. config/bootloaders/
# Thème graphique (desktop) : GRUB (UEFI) + isolinux (BIOS)
if [[ "$PROFILE" == "desktop" && -f "$ROOT_DIR/artwork/generated/splash-640x480.png" ]]; then
  echo "🎨 Thème de boot personnalisé"
  find config/bootloaders -name 'splash.svg*' -delete
  # isolinux/syslinux impose 640x480 ; GRUB reçoit une version 16:9 qu'il met à l'échelle
  cp "$ROOT_DIR/artwork/generated/splash-640x480.png" config/bootloaders/splash.png
  for d in config/bootloaders/*/; do
    case "$(basename "$d")" in
      grub*) cp "$ROOT_DIR/artwork/generated/splash-1920x1080.png" "$d/splash.png" ;;
      *)     cp "$ROOT_DIR/artwork/generated/splash-640x480.png"   "$d/splash.png" ;;
    esac
  done
fi

# ---------- Installeur Debian : préconfiguration + bannière ----------
install -d config/includes.installer/usr/share/graphics config/includes.binary
cp "$ROOT_DIR/installer/preseed.cfg" config/includes.installer/preseed.cfg
cp "$ROOT_DIR"/installer/graphics/*.png config/includes.installer/usr/share/graphics/
rm -rf config/includes.binary/preseed config/includes.binary/devsecos
if [[ "$PROFILE" == "server" ]]; then
  install -d config/includes.binary/preseed
  HASH="$(openssl passwd -6 "${SERVER_AUTO_PASSWORD}")"
  sed "s|@PASSWORD_HASH@|${HASH}|" "$ROOT_DIR/installer/server-auto.cfg" > config/includes.binary/preseed/server-auto.cfg
  if [[ -s "$ROOT_DIR/server/authorized_keys" ]]; then
    install -d config/includes.binary/devsecos
    install -m 0644 "$ROOT_DIR/server/authorized_keys" config/includes.binary/devsecos/authorized_keys
    echo "🔑 Clé(s) SSH ajoutée(s) pour l'installation automatique"
  fi
fi

# Hooks exécutés dans le chroot pendant le build
install -d config/hooks/normal
install -m 0755 "$ROOT_DIR"/common/hooks/*.hook.chroot config/hooks/normal/
# Hook binaire : libellés du menu de boot + installation automatique (server)
sed "s/@PROFILE@/$PROFILE/" "$ROOT_DIR/installer/menu.hook.binary" > config/hooks/normal/9000-devsecos-menu.hook.binary
chmod 0755 config/hooks/normal/9000-devsecos-menu.hook.binary

# Jeton GitHub optionnel (supprimé par le hook, jamais présent dans l'ISO)
if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  install -d -m 0700 config/includes.chroot/root
  ( umask 077; echo "$GITHUB_TOKEN" > config/includes.chroot/root/.devsecos-gh-token )
else
  rm -f config/includes.chroot/root/.devsecos-gh-token
fi

# Groupes de l'utilisateur live
install -d config/includes.chroot/etc/live/config.conf.d
cat > config/includes.chroot/etc/live/config.conf.d/10-user.conf <<EOF
LIVE_USER_DEFAULT_GROUPS="${LIVE_GROUPS}"
LIVE_USER_FULLNAME="${OS_NAME} user"
EOF

# ---------- Build ----------
echo "🚀 Build de l'ISO (compter 20 à 60 min selon la connexion)"
lb build 2>&1 | tee "$OUT_DIR/build-${PROFILE}.log"

ISO="$(ls -1t ./*.iso 2>/dev/null | head -1 || true)"
if [[ -z "$ISO" ]]; then
  echo "❌ Pas d'ISO produite — voir $OUT_DIR/build-${PROFILE}.log"
  exit 1
fi
FINAL="$OUT_DIR/${OS_SLUG}-${OS_VERSION}-${PROFILE}-${ARCH}.iso"
mv "$ISO" "$FINAL"
(cd "$OUT_DIR" && sha256sum "$(basename "$FINAL")" > "$(basename "$FINAL").sha256")
echo "✅ ISO prête : $FINAL"
if [[ "$PROFILE" == "desktop" ]]; then
  echo "🎨 Images de boot embarquées dans l'ISO :"
  find binary -name 'splash.png' -printf '   %p (%s octets)\n' 2>/dev/null || true
fi

# Libère l'espace (chroot, binary) en gardant le cache de paquets pour les prochains builds
echo "🧹 Nettoyage du répertoire de build (cache conservé)"
lb clean >/dev/null 2>&1 || true
