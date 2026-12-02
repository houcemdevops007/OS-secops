#!/usr/bin/env bash
# =============================================================
#  verify-iso.sh — contrôle automatique d'une ISO DevSecOS
#  Usage : sudo tests/verify-iso.sh out/devsecos-1.0-desktop-amd64.iso [desktop|server]
#  Inspecte le système (squashfs), les initrd, les menus de boot,
#  sans démarrer l'ISO. Code de sortie 1 si un contrôle bloquant échoue.
#  Prérequis : squashfs-tools (>= 4.6), xorriso, cpio, zstd, initramfs-tools-core
# =============================================================
set -uo pipefail
ISO="${1:?usage: verify-iso.sh <iso> [desktop|server]}"
PROFILE="${2:-$( [[ "$ISO" == *desktop* ]] && echo desktop || echo server )}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
PASS=0; FAIL=0; WARN=0
REPORT="${REPORT:-$(dirname "$ISO")/verify-$PROFILE.txt}"
: > "$REPORT"

out()  { echo "$*" | tee -a "$REPORT"; }
pass() { PASS=$((PASS+1)); out "  ✅ $*"; }
fail() { FAIL=$((FAIL+1)); out "  ❌ $*"; }
warnc(){ WARN=$((WARN+1)); out "  ⚠️  $*"; }
section() { out ""; out "── $* ──"; }

extract() { xorriso -osirrox on -indev "$ISO" -extract "$1" "$2" >/dev/null 2>&1; }

section "ISO ($PROFILE) : $(basename "$ISO") — $(du -h "$ISO" | cut -f1)"
SQ="$W/filesystem.squashfs"
if extract /live/filesystem.squashfs "$SQ"; then pass "squashfs extrait"; else fail "squashfs introuvable"; exit 1; fi
unsquashfs -lls "$SQ" > "$W/list.txt" 2>/dev/null
LIST="$W/list.txt"
cat_fs() { local t="$W/cat.$$"; unsquashfs -cat "$SQ" "$1" > "$t" 2>/dev/null; cat "$t"; rm -f "$t"; }
fs_grep() { local t="$W/fsgrep"; unsquashfs -cat "$SQ" "$1" > "$t" 2>/dev/null; grep -aqE "$2" "$t"; }
has()    { grep -qE "squashfs-root$1( |$)" "$LIST"; }
must_file() { if has "$1"; then pass "$2"; else fail "$2 — absent : $1"; fi; }
must_grep() { if fs_grep "$1" "$2"; then pass "$3"; else fail "$3 — '$2' absent de $1"; fi; }

section "Rapport du build (hook)"
if cat_fs /usr/local/lib/devsecos/build-report.txt > "$W/report.txt" && [[ -s "$W/report.txt" ]]; then
  sed 's/^/     /' "$W/report.txt" | tee -a "$REPORT"
  grep -q 'branding: rc=0' "$W/report.txt" && pass "branding OK" || fail "branding en échec"
  grep -q 'durcissement: rc=0' "$W/report.txt" && pass "durcissement OK" || fail "durcissement en échec"
else
  fail "build-report.txt absent (hook non exécuté ?)"
fi

section "Identité"
must_grep /usr/lib/os-release 'PRETTY_NAME="DevSecOS' "os-release = DevSecOS"
must_grep /usr/lib/os-release '^ID=debian' "ID=debian conservé (compatibilité dépôts)"
must_file /etc/update-motd.d/05-devsecos "motd DevSecOS"
must_file /usr/local/bin/devsecos-check "commande devsecos-check"

must_grep /etc/default/keyboard '^XKBLAYOUT="fr"' "clavier AZERTY par défaut"
# La langue est fixée au boot live (locales=fr_FR.UTF-8) puis par l'installeur ; live-build réécrit /etc/default/locale.
if fs_grep /etc/locale.gen '^fr_FR.UTF-8'; then pass "locale fr_FR générée"; else warnc "locale fr_FR absente de locale.gen"; fi

section "Services"
if grep -qE 'wants/(ssh|sshd)\.(service|socket)( |$)' "$LIST"; then pass "SSH activé au démarrage"; else fail "SSH non activé au démarrage"; fi
must_file /etc/systemd/system/multi-user.target.wants/devsecos-firstboot.service "service de premier démarrage activé"
must_file /etc/systemd/system/multi-user.target.wants/ufw.service "UFW activé"
must_file /etc/systemd/system/multi-user.target.wants/fail2ban.service "fail2ban activé"
must_grep /etc/ufw/ufw.conf '^ENABLED=yes' "UFW actif au boot"
must_file /usr/sbin/lvm "lvm2 présent (installations LVM)"
must_file /usr/lib/user-setup/user-setup-apply "user-setup présent (compte live)"
BADG="$(cat_fs /etc/group | awk -F: '$3>=1000 && $3<60000 {print $1"("$3")"}' | tr '\n' ' ')"
BADU="$(cat_fs /etc/passwd | awk -F: '$3>=1000 && $3<60000 {print $1"("$3")"}' | tr '\n' ' ')"
if [[ -z "$BADG$BADU" ]]; then pass "UID/GID 1000 libres pour le compte live et le premier utilisateur"
else fail "IDs >= 1000 déjà pris dans l'image : $BADG$BADU"; fi

section "Outils"
for b in docker kubectl helm k9s kubectx argocd oc kustomize flux stern kind minikube istioctl \
         terraform tofu terragrunt packer vault ansible aws eksctl gcloud az \
         trivy grype syft cosign gitleaks trufflehog checkov semgrep sops yq gh; do
  if grep -qE "squashfs-root/usr/(local/)?bin/$b( |$)" "$LIST"; then pass "$b"; else warnc "$b absent"; fi
done

if [[ "$PROFILE" == "desktop" ]]; then
  section "Bureau GNOME"
  must_file /usr/bin/gnome-shell "gnome-shell installé"
  must_file /usr/sbin/gdm3 "GDM installé"
  must_file /usr/share/backgrounds/devsecos/wallpaper.png "fond d'écran présent"
  must_file /usr/share/glib-2.0/schemas/90_devsecos.gschema.override "réglages GNOME présents"
  # Le schéma compilé doit contenir notre chemin de fond d'écran
  if fs_grep /usr/share/glib-2.0/schemas/gschemas.compiled 'devsecos/wallpaper.png'; then
    pass "fond d'écran compilé dans gschemas.compiled"
  else fail "fond d'écran NON compilé (glib-compile-schemas)"; fi
  if fs_grep /usr/share/gnome-shell/gnome-shell-theme.gresource 'devsecos/login.png'; then
    pass "fond GDM intégré au thème gnome-shell"
  else fail "fond GDM absent du thème gnome-shell"; fi
  must_file /etc/dconf/db/gdm "base dconf GDM compilée (logo)"
  if unsquashfs -cat "$SQ" /usr/share/glib-2.0/schemas/gschemas.compiled 2>/dev/null > "$W/gs" && grep -aPq 'xkb\x00fr' "$W/gs"; then pass "GNOME : clavier fr par défaut"; else warnc "GNOME : clavier fr non trouvé dans le schéma compilé"; fi
  EXT="$(grep -oE 'squashfs-root/usr/share/gnome-shell/extensions/[^/ ]+( |$)' "$LIST" | sed 's|.*/||' | sort -u | tr '\n' ' ')"
  out "     extensions installées : ${EXT:-aucune}"
  echo "$EXT" | grep -q 'dash-to-dock' && pass "extension dock" || warnc "extension dash-to-dock absente"
  echo "$EXT" | grep -qi 'appindicator' && pass "extension appindicator" || warnc "extension appindicator absente"
  if fs_grep /usr/share/glib-2.0/schemas/gschemas.compiled 'dash-to-dock@micxgx'; then pass "extensions activées par défaut"; else fail "extensions non activées par défaut"; fi

  section "Plymouth / GRUB"
  if grep -qE 'default\.plymouth -> .*devsecos' "$LIST" || fs_grep /etc/plymouth/plymouthd.conf '^Theme=devsecos'; then
    pass "Plymouth : thème devsecos par défaut"
  else fail "Plymouth : thème devsecos non sélectionné"; fi
  must_grep /etc/default/grub.d/90-devsecos.cfg 'GRUB_BACKGROUND=' "fond GRUB du système installé"

  section "Calamares"
  must_grep /etc/calamares/settings.conf 'branding:[[:space:]]*devsecos' "settings.conf → branding devsecos"
  must_file /etc/calamares/branding/devsecos/branding.desc "branding.desc"
  must_file /etc/calamares/branding/devsecos/show.qml "diaporama show.qml"
  if grep -lE 'install-debian|calamares' "$LIST" >/dev/null; then
    L="$(grep -oE 'squashfs-root/usr/share/applications/[^ ]*install-debian[^ ]*\.desktop' "$LIST" | head -1 | sed 's|squashfs-root||')"
    if [[ -n "$L" ]]; then must_grep "$L" '^Name=Installer DevSecOS' "lanceur renommé ($L)"; else warnc "lanceur install-debian non trouvé"; fi
  fi
fi

section "Menus de boot"
extract /boot/grub "$W/grub"
if grep -rqs "Essayer DevSecOS" "$W/grub"; then pass "GRUB : entrées traduites"; else fail "GRUB : libellés non traduits"; fi
[[ "$PROFILE" == "server" ]] && { grep -rqs "Installation automatique" "$W/grub" && pass "GRUB : entrée Installation automatique" || fail "GRUB : entrée automatique absente"; }
[[ "$PROFILE" == "desktop" ]] && { [[ -f "$W/grub/splash.png" ]] && pass "GRUB : image de fond" || fail "GRUB : splash.png absent"; }

section "Paquets retirés par l'installeur"
if extract /live/filesystem.packages-remove "$W/remove.txt"; then
  out "     $(tr '\n' ' ' < "$W/remove.txt")"
  BAD="$(grep -vE '^(live-boot|live-boot-initramfs-tools|live-config|live-config-systemd|live-config-sysvinit|live-tools)$' "$W/remove.txt" | grep . | tr '\n' ' ')"
  if [[ -z "$BAD" ]]; then pass "seuls les paquets live seront retirés à l'installation"
  else fail "l'installeur retirerait aussi : $BAD"; fi
else
  pass "aucune liste de paquets à retirer"
fi

section "Installeur Debian (initrd)"
for i in /install/initrd.gz /install/gtk/initrd.gz; do
  if extract "$i" "$W/initrd.gz"; then
    zcat "$W/initrd.gz" | cpio -t 2>/dev/null > "$W/initrd.txt"
    grep -qx 'preseed.cfg' "$W/initrd.txt" && pass "$i : preseed.cfg" || fail "$i : preseed.cfg absent"
    grep -q 'usr/share/graphics/logo_debian.png' "$W/initrd.txt" && pass "$i : bannière" || warnc "$i : bannière absente"
  fi
done
[[ "$PROFILE" == "server" ]] && { extract /preseed/server-auto.cfg "$W/auto.cfg" && pass "preseed automatique sur l'ISO" || fail "preseed automatique absent"; }

section "Initrd live (Plymouth)"
LI="$(xorriso -indev "$ISO" -find /live -name 'initrd.img*' 2>/dev/null | tr -d "'" | head -1)"
if [[ -n "$LI" ]] && extract "$LI" "$W/live-initrd"; then
  if lsinitramfs "$W/live-initrd" 2>/dev/null | grep -q 'plymouth/themes/devsecos'; then
    pass "thème Plymouth inclus dans l'initrd live"
  else
    [[ "$PROFILE" == "desktop" ]] && fail "thème Plymouth absent de l'initrd live" || pass "initrd live lisible"
  fi
else
  warnc "initrd live non trouvé"
fi

out ""
out "RÉSULTAT ($PROFILE) : $PASS OK, $WARN avertissement(s), $FAIL échec(s)"
(( FAIL == 0 ))
