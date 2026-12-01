#!/usr/bin/env bash
# =============================================================
#  gdm-background.sh — image de fond de l'écran de connexion GDM
#  GNOME ne propose pas de réglage pour ça : on recompile le thème
#  gnome-shell (gresource) en ajoutant notre CSS. L'original est
#  conservé via dpkg-divert (les mises à jour de gnome-shell
#  écrivent dans le fichier dévié) ; relancer ce script après une
#  mise à jour de gnome-shell pour réappliquer l'image.
#  Usage : sudo gdm-background.sh [/chemin/image.png]
# =============================================================
set -euo pipefail
IMG="${1:-/usr/share/backgrounds/devsecos/login.png}"
GR=/usr/share/gnome-shell/gnome-shell-theme.gresource
ORIG="$GR.debian"

[[ -f "$IMG" ]] || { echo "Image introuvable : $IMG" >&2; exit 1; }
command -v gresource >/dev/null && command -v glib-compile-resources >/dev/null \
  || { echo "gresource/glib-compile-resources manquants (libglib2.0-bin, libglib2.0-dev-bin)" >&2; exit 1; }

if ! dpkg-divert --list "$GR" | grep -q devsecos; then
  [[ -f "$GR" ]] || { echo "$GR introuvable (gnome-shell absent ?)" >&2; exit 1; }
  dpkg-divert --package devsecos --no-rename --add --divert "$ORIG" "$GR"
  cp -a "$GR" "$ORIG"
fi

W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
PREFIX=/org/gnome/shell/theme
for r in $(gresource list "$ORIG"); do
  f="$W/theme/${r#"$PREFIX"/}"
  mkdir -p "$(dirname "$f")"
  gresource extract "$ORIG" "$r" > "$f"
done

css_count=0
for css in "$W"/theme/*.css; do
  cat >> "$css" <<CSS

/* --- DevSecOS : fond de l'écran de connexion --- */
#lockDialogGroup {
  background: #0b1220 url("file://$IMG");
  background-repeat: no-repeat;
  background-size: cover;
  background-position: center;
}
CSS
  css_count=$((css_count + 1))
done
(( css_count > 0 )) || { echo "Aucune feuille CSS dans le thème" >&2; exit 1; }

{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo "<gresources><gresource prefix=\"$PREFIX\">"
  (cd "$W/theme" && find . -type f | sed 's|^\./||' | sort | sed 's|.*|<file>&</file>|')
  echo '</gresource></gresources>'
} > "$W/theme.xml"

glib-compile-resources --sourcedir="$W/theme" --target="$GR.new" "$W/theme.xml"
mv -f "$GR.new" "$GR"
echo "GDM : fond appliqué ($IMG, $css_count feuilles CSS)"
