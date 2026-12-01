#!/usr/bin/env bash
# =============================================================
#  lib.sh — fonctions communes aux scripts DevSecOS
# =============================================================

C_OK=$'\e[32m'; C_WARN=$'\e[33m'; C_ERR=$'\e[31m'; C_INFO=$'\e[36m'; C_RST=$'\e[0m'
log()  { echo "${C_INFO}[devsecos]${C_RST} $*"; }
ok()   { echo "${C_OK}[  ok  ]${C_RST} $*"; }
warn() { echo "${C_WARN}[ warn ]${C_RST} $*" >&2; }
err()  { echo "${C_ERR}[ fail ]${C_RST} $*" >&2; }

export DEBIAN_FRONTEND=noninteractive
APT_OPTS=(-y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

# Infos système
# shellcheck disable=SC1091
. /etc/os-release
DISTRO_ID="${ID}"                         # debian | ubuntu
DISTRO_CODENAME="${VERSION_CODENAME:-}"   # trixie, bookworm, noble...
ARCH="$(dpkg --print-architecture)"       # amd64 | arm64
# shellcheck disable=SC2034  # UNAME_ARCH utilisé par les scripts appelants
case "$ARCH" in
  amd64) UNAME_ARCH="x86_64" ;;
  arm64) UNAME_ARCH="aarch64" ;;
  *) err "Architecture non supportée : $ARCH"; exit 1 ;;
esac

BIN_DIR="/usr/local/bin"
KEYRING_DIR="/etc/apt/keyrings"
TMP_ROOT="$(mktemp -d /tmp/devsecos.XXXXXX)"
trap 'rm -rf "$TMP_ROOT"' EXIT

# Jeton GitHub optionnel (évite la limite de 60 appels API/heure)
GH_AUTH=()
if [[ -z "${GITHUB_TOKEN:-}" && -f /root/.devsecos-gh-token ]]; then
  GITHUB_TOKEN="$(cat /root/.devsecos-gh-token)"
fi
[[ -n "${GITHUB_TOKEN:-}" ]] && GH_AUTH=(-H "Authorization: Bearer ${GITHUB_TOKEN}")

fetch() { curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 20 "$@"; }

# ---------- APT ----------
apt_update() { apt-get update -q; }

apt_install() { apt-get install "${APT_OPTS[@]}" "$@"; }

# Installe uniquement les paquets disponibles dans les dépôts configurés
apt_install_available() {
  local pkg available=() missing=()
  for pkg in "$@"; do
    if apt-cache show "$pkg" >/dev/null 2>&1; then available+=("$pkg"); else missing+=("$pkg"); fi
  done
  ((${#missing[@]})) && warn "Paquets absents de $DISTRO_ID/$DISTRO_CODENAME (ignorés) : ${missing[*]}"
  ((${#available[@]})) && apt_install "${available[@]}"
  return 0
}

# Lit un fichier .optional (paquets séparés par espaces/lignes, # = commentaire)
read_pkg_file() { [[ -f "$1" ]] && sed 's/#.*//' "$1" | tr -s ' \t' '\n' | grep -v '^$' || true; }

# add_apt_repo <nom> <url_clé_gpg> <ligne "URL suite composants">
add_apt_repo() {
  local name="$1" key_url="$2" repo="$3"
  install -d -m 0755 "$KEYRING_DIR"
  fetch "$key_url" | gpg --dearmor --yes -o "$KEYRING_DIR/$name.gpg" || return 1
  chmod 0644 "$KEYRING_DIR/$name.gpg"
  echo "deb [arch=$ARCH signed-by=$KEYRING_DIR/$name.gpg] $repo" > "/etc/apt/sources.list.d/$name.list"
}

# Renvoie le codename si le dépôt le supporte, sinon un fallback (ex. bookworm)
repo_codename() {
  local base_url="$1" fallback="$2"
  if fetch -o /dev/null "$base_url/dists/$DISTRO_CODENAME/Release" 2>/dev/null; then
    echo "$DISTRO_CODENAME"
  else
    warn "$base_url ne supporte pas encore '$DISTRO_CODENAME' → utilisation de '$fallback'"
    echo "$fallback"
  fi
}

# ---------- GitHub releases ----------
# gh_release_json <owner/repo>  → JSON de la dernière release (mis en cache)
gh_release_json() {
  local repo="$1" cache="$TMP_ROOT/gh_${1//\//_}.json"
  if [[ ! -s "$cache" ]]; then
    fetch "${GH_AUTH[@]}" -H "Accept: application/vnd.github+json" \
      "https://api.github.com/repos/$repo/releases/latest" -o "$cache" || return 1
  fi
  cat "$cache"
}

gh_latest_tag() { gh_release_json "$1" | jq -r '.tag_name'; }

# gh_asset_url <owner/repo> <regex amd64> <regex arm64>
gh_asset_url() {
  local repo="$1" rx
  [[ "$ARCH" == "amd64" ]] && rx="$2" || rx="$3"
  gh_release_json "$repo" | jq -r '.assets[].browser_download_url' \
    | grep -Eiv '\.(sig|pem|asc|sbom|spdx|json|sha256|sha256sum|sha512|intoto\.jsonl|bundle|txt|cert)$' \
    | grep -Ei "$rx" | head -1
}

# Vérifie le SHA256 d'un fichier téléchargé depuis une release GitHub, si publié
gh_verify_checksum() {
  local repo="$1" url="$2" file="$3" name name_rx assets sums_url expected="" actual
  name="$(basename "$url")"
  name_rx="${name//./\\.}"
  assets="$(gh_release_json "$repo" | jq -r '.assets[].browser_download_url')"
  # 1) fichier de checksum dédié à cet asset (<asset>.sha256 / .sha256sum)
  sums_url="$(grep -E "/${name_rx}\.(sha256|sha256sum)$" <<<"$assets" | head -1)"
  if [[ -n "$sums_url" ]]; then
    expected="$(fetch "$sums_url" | awk 'NR==1{print $1}')"
  else
    # 2) fichier global de checksums contenant le nom de l'asset
    for sums_url in $(grep -Ei '/[^/]*(checksums|sha256sums?)[^/]*$' <<<"$assets" \
                      | grep -Eiv '\.(sig|pem|asc|cert|bundle)$'); do
      expected="$(fetch "$sums_url" | grep -E "([[:space:]]|\*|/)${name_rx}$" | awk '{print $1}' | head -1)"
      [[ -n "$expected" ]] && break
    done
  fi
  if [[ -z "$expected" ]]; then
    warn "$name : aucune somme SHA256 publiée — vérification impossible"
    return 0
  fi
  actual="$(sha256sum "$file" | awk '{print $1}')"
  if [[ "$expected" != "$actual" ]]; then
    err "$name : SHA256 invalide (attendu $expected, obtenu $actual)"
    return 1
  fi
  ok "$name : SHA256 vérifié"
}

# install_from_github <bin> <owner/repo> <regex amd64> <regex arm64>
# Gère .deb, .tar.gz/.tgz, .zip et binaire brut.
install_from_github() {
  local bin="$1" repo="$2" url file work found
  url="$(gh_asset_url "$repo" "$3" "$4")" || return 1
  if [[ -z "$url" || "$url" == "null" ]]; then err "$bin : aucun asset trouvé dans $repo"; return 1; fi
  work="$TMP_ROOT/$bin"; mkdir -p "$work"
  file="$work/$(basename "$url")"
  log "$bin ← $url"
  fetch -o "$file" "$url" || return 1
  gh_verify_checksum "$repo" "$url" "$file" || return 1

  case "$file" in
    *.deb)          apt_install "$file" ;;
    *.tar.gz|*.tgz) tar -xzf "$file" -C "$work" ;;
    *.zip)          unzip -qo "$file" -d "$work" ;;
    *)              install -m 0755 "$file" "$BIN_DIR/$bin" ;;
  esac
  if [[ "$file" =~ \.(tar\.gz|tgz|zip)$ ]]; then
    found="$(find "$work" -type f -name "$bin" | head -1)"
    [[ -z "$found" ]] && found="$(find "$work" -type f -name "${bin}*" ! -name '*.*' | head -1)"
    [[ -z "$found" ]] && { err "$bin : binaire introuvable dans l'archive"; return 1; }
    install -m 0755 "$found" "$BIN_DIR/$bin"
  fi
}

# ---------- pipx global ----------
pipx_global() {
  PIPX_HOME=/opt/pipx PIPX_BIN_DIR="$BIN_DIR" PIPX_MAN_DIR=/usr/local/share/man \
    pipx install --force "$@"
}
