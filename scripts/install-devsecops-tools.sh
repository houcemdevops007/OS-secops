#!/usr/bin/env bash
# =============================================================
#  install-devsecops-tools.sh — outillage DevSecOps
#
#  Usage : sudo ./install-devsecops-tools.sh [desktop|server]
#
#  Fonctionne pendant le build de l'ISO (hook live-build) ET sur
#  n'importe quelle Debian 12/13 ou Ubuntu 22.04/24.04 existante
#  (VM, EC2, Proxmox...). Relancer le script = mettre à jour les outils.
#
#  Variables :
#    STRICT=1        échoue si un seul outil échoue (défaut : 0 = continue)
#    WITH_AZURE=0    n'installe pas Azure CLI        (défaut : 1)
#    WITH_GCLOUD=0   n'installe pas Google Cloud CLI (défaut : 1)
#    WITH_ZAP=0      n'installe pas OWASP ZAP sur le desktop (défaut : 1)
#    ONLY="trivy k9s" n'installe que ces outils (noms des fonctions t_*)
#    GITHUB_TOKEN    jeton GitHub pour lever la limite d'API
# =============================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

[[ $EUID -eq 0 ]] || { err "Lance ce script en root (sudo)."; exit 1; }

PROFILE="${1:-$(cat "$SCRIPT_DIR/PROFILE" 2>/dev/null || echo server)}"
[[ "$PROFILE" == "desktop" || "$PROFILE" == "server" ]] || { err "Profil inconnu : $PROFILE"; exit 1; }
STRICT="${STRICT:-0}"; WITH_AZURE="${WITH_AZURE:-1}"; WITH_GCLOUD="${WITH_GCLOUD:-1}"; WITH_ZAP="${WITH_ZAP:-1}"
ONLY="${ONLY:-}"
PKG_DIR="$SCRIPT_DIR/packages"
[[ -d "$PKG_DIR" ]] || PKG_DIR="$SCRIPT_DIR/../packages"

OK_LIST=(); FAIL_LIST=()

# ============================================================
#  Outils — une fonction t_<nom> par outil
# ============================================================

# ---------- Prérequis + paquets Debian optionnels ----------
t_base() {
  apt_update && apt_install ca-certificates curl gnupg jq unzip tar git pipx python3-venv || return 1
  local pkgs
  # shellcheck disable=SC2207
  pkgs=($(read_pkg_file "$PKG_DIR/common.optional") $(read_pkg_file "$PKG_DIR/$PROFILE.optional"))
  apt_install_available ansible "${pkgs[@]}"
}

# ---------- Conteneurs ----------
t_docker() {
  local cn
  cn="$(repo_codename "https://download.docker.com/linux/$DISTRO_ID" bookworm)"
  if add_apt_repo docker "https://download.docker.com/linux/$DISTRO_ID/gpg" \
       "https://download.docker.com/linux/$DISTRO_ID $cn stable" \
     && apt_update \
     && apt_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin; then
    return 0
  fi
  warn "Dépôt Docker indisponible → paquets Debian docker.io"
  rm -f /etc/apt/sources.list.d/docker.list; apt_update
  apt_install docker.io && apt_install_available docker-compose docker-buildx
}

t_dive()     { install_from_github dive wagoodman/dive '_linux_amd64\.deb$' '_linux_arm64\.deb$'; }
t_hadolint() { install_from_github hadolint hadolint/hadolint '/hadolint-linux-x86_64$' '/hadolint-linux-arm64$'; }

# ---------- Kubernetes ----------
t_kubectl() {
  local v base
  v="$(fetch https://dl.k8s.io/release/stable.txt)" || return 1
  base="https://dl.k8s.io/release/$v/bin/linux/$ARCH"
  fetch -o "$TMP_ROOT/kubectl" "$base/kubectl" || return 1
  echo "$(fetch "$base/kubectl.sha256")  $TMP_ROOT/kubectl" | sha256sum -c --quiet || { err "kubectl : SHA256 invalide"; return 1; }
  install -m 0755 "$TMP_ROOT/kubectl" "$BIN_DIR/kubectl"
}

t_helm() {
  local tag f
  tag="$(gh_latest_tag helm/helm)" || return 1
  f="helm-$tag-linux-$ARCH.tar.gz"
  fetch -o "$TMP_ROOT/$f" "https://get.helm.sh/$f" || return 1
  echo "$(fetch "https://get.helm.sh/$f.sha256sum" | awk '{print $1}')  $TMP_ROOT/$f" | sha256sum -c --quiet || { err "helm : SHA256 invalide"; return 1; }
  tar -xzf "$TMP_ROOT/$f" -C "$TMP_ROOT" && install -m 0755 "$TMP_ROOT/linux-$ARCH/helm" "$BIN_DIR/helm"
}

t_k9s()     { install_from_github k9s derailed/k9s '/k9s_linux_amd64\.deb$' '/k9s_linux_arm64\.deb$'; }
t_kubectx() {
  install_from_github kubectx ahmetb/kubectx 'kubectx_.*_linux_x86_64\.tar\.gz$' 'kubectx_.*_linux_arm64\.tar\.gz$' &&
  install_from_github kubens  ahmetb/kubectx 'kubens_.*_linux_x86_64\.tar\.gz$'  'kubens_.*_linux_arm64\.tar\.gz$'
}
t_kind()    { install_from_github kind kubernetes-sigs/kind '/kind-linux-amd64$' '/kind-linux-arm64$'; }
t_argocd()  { install_from_github argocd argoproj/argo-cd '/argocd-linux-amd64$' '/argocd-linux-arm64$'; }
t_kubescape() {
  install_from_github kubescape kubescape/kubescape '/kubescape_[0-9.]+_linux_amd64\.deb$' '/kubescape_[0-9.]+_linux_arm64\.deb$'
}

# ---------- Infrastructure as Code ----------
t_hashicorp() {
  local cn pkgs=(terraform vault packer)
  cn="$(repo_codename https://apt.releases.hashicorp.com bookworm)"
  add_apt_repo hashicorp https://apt.releases.hashicorp.com/gpg "https://apt.releases.hashicorp.com $cn main" \
    && apt_update && apt_install "${pkgs[@]}" || return 1
  # Le paquet vault installe un service serveur : on ne garde que la CLI active
  systemctl disable vault.service >/dev/null 2>&1 || true
}
t_opentofu() { install_from_github tofu opentofu/opentofu '/tofu_.*_amd64\.deb$' '/tofu_.*_arm64\.deb$'; }
t_terraform_tools() {
  install_from_github tflint terraform-linters/tflint 'tflint_linux_amd64\.zip$' 'tflint_linux_arm64\.zip$' &&
  install_from_github terraform-docs terraform-docs/terraform-docs 'linux-amd64\.tar\.gz$' 'linux-arm64\.tar\.gz$'
}

# ---------- Sécurité : scan, SBOM, signature, secrets ----------
t_trivy()  { install_from_github trivy aquasecurity/trivy '_Linux-64bit\.deb$' '_Linux-ARM64\.deb$'; }
t_grype()  { install_from_github grype anchore/grype '_linux_amd64\.deb$' '_linux_arm64\.deb$'; }
t_syft()   { install_from_github syft anchore/syft '_linux_amd64\.deb$' '_linux_arm64\.deb$'; }
t_cosign() { install_from_github cosign sigstore/cosign '/cosign-linux-amd64$' '/cosign-linux-arm64$'; }
t_gitleaks()   { install_from_github gitleaks gitleaks/gitleaks '_linux_x64\.tar\.gz$' '_linux_arm64\.tar\.gz$'; }
t_trufflehog() { install_from_github trufflehog trufflesecurity/trufflehog '_linux_amd64\.tar\.gz$' '_linux_arm64\.tar\.gz$'; }
t_sops()   { install_from_github sops getsops/sops '/sops-v.*\.linux\.amd64$' '/sops-v.*\.linux\.arm64$'; }
t_age()    { apt_install_available age; }

t_python_tools() {
  local tools=(checkov semgrep ansible-lint pre-commit bandit yamllint cfn-lint)
  local t rc=0
  for t in "${tools[@]}"; do pipx_global "$t" || { warn "pipx : $t en échec"; rc=1; }; done
  return $rc
}

# ---------- Cloud ----------
t_awscli() {
  local zip="$TMP_ROOT/awscliv2.zip"
  fetch -o "$zip" "https://awscli.amazonaws.com/awscli-exe-linux-${UNAME_ARCH}.zip" || return 1
  unzip -qo "$zip" -d "$TMP_ROOT" || return 1
  "$TMP_ROOT/aws/install" --update --bin-dir "$BIN_DIR" --install-dir /usr/local/aws-cli
}
t_azure()  { pipx_global azure-cli; }
t_gcloud() {
  add_apt_repo google-cloud https://packages.cloud.google.com/apt/doc/apt-key.gpg \
    "https://packages.cloud.google.com/apt cloud-sdk main" && apt_update \
    && apt_install google-cloud-cli && apt_install_available google-cloud-cli-gke-gcloud-auth-plugin
}

# AWS : eksctl + Session Manager plugin (aws ssm start-session)
t_aws_extras() {
  local rc=0 a
  install_from_github eksctl eksctl-io/eksctl 'eksctl_Linux_amd64\.tar\.gz$' 'eksctl_Linux_arm64\.tar\.gz$' || rc=1
  [[ "$ARCH" == "amd64" ]] && a=ubuntu_64bit || a=ubuntu_arm64
  fetch -o "$TMP_ROOT/ssm.deb" "https://s3.amazonaws.com/session-manager-downloads/plugin/latest/$a/session-manager-plugin.deb" \
    && apt_install "$TMP_ROOT/ssm.deb" || rc=1
  return $rc
}

# OpenShift : oc (miroir officiel Red Hat)
t_oc() {
  local f
  [[ "$ARCH" == "amd64" ]] && f=openshift-client-linux.tar.gz || f=openshift-client-linux-arm64.tar.gz
  fetch -o "$TMP_ROOT/$f" "https://mirror.openshift.com/pub/openshift-v4/clients/ocp/stable/$f" || return 1
  tar -xzf "$TMP_ROOT/$f" -C "$TMP_ROOT" oc && install -m 0755 "$TMP_ROOT/oc" "$BIN_DIR/oc"
}

# ---------- Outils GitHub déclarés en table ----------
# nom => "binaire|owner/repo|regex amd64|regex arm64"
declare -A GH_SPEC=(
  # Kubernetes / GitOps
  [kustomize]='kustomize|kubernetes-sigs/kustomize|kustomize_v.*_linux_amd64\.tar\.gz$|kustomize_v.*_linux_arm64\.tar\.gz$'
  [helmfile]='helmfile|helmfile/helmfile|helmfile_.*_linux_amd64\.tar\.gz$|helmfile_.*_linux_arm64\.tar\.gz$'
  [flux]='flux|fluxcd/flux2|flux_.*_linux_amd64\.tar\.gz$|flux_.*_linux_arm64\.tar\.gz$'
  [kubeseal]='kubeseal|bitnami-labs/sealed-secrets|kubeseal-.*-linux-amd64\.tar\.gz$|kubeseal-.*-linux-arm64\.tar\.gz$'
  [stern]='stern|stern/stern|stern_.*_linux_amd64\.tar\.gz$|stern_.*_linux_arm64\.tar\.gz$'
  [minikube]='minikube|kubernetes/minikube|/minikube-linux-amd64$|/minikube-linux-arm64$'
  [istioctl]='istioctl|istio/istio|istioctl-[0-9.]+-linux-amd64\.tar\.gz$|istioctl-[0-9.]+-linux-arm64\.tar\.gz$'
  [cilium]='cilium|cilium/cilium-cli|cilium-linux-amd64\.tar\.gz$|cilium-linux-arm64\.tar\.gz$'
  [velero]='velero|vmware-tanzu/velero|velero-v.*-linux-amd64\.tar\.gz$|velero-v.*-linux-arm64\.tar\.gz$'
  [kubeconform]='kubeconform|yannh/kubeconform|kubeconform-linux-amd64\.tar\.gz$|kubeconform-linux-arm64\.tar\.gz$'
  [kube_linter]='kube-linter|stackrox/kube-linter|/kube-linter-linux\.tar\.gz$|/kube-linter-linux_arm64\.tar\.gz$'
  [popeye]='popeye|derailed/popeye|popeye_linux_amd64\.tar\.gz$|popeye_linux_arm64\.tar\.gz$'
  [kyverno]='kyverno|kyverno/kyverno|kyverno-cli_v.*_linux_x86_64\.tar\.gz$|kyverno-cli_v.*_linux_arm64\.tar\.gz$'
  # IaC / politiques
  [terragrunt]='terragrunt|gruntwork-io/terragrunt|/terragrunt_linux_amd64$|/terragrunt_linux_arm64$'
  [infracost]='infracost|infracost/infracost|infracost-linux-amd64\.tar\.gz$|infracost-linux-arm64\.tar\.gz$'
  [conftest]='conftest|open-policy-agent/conftest|conftest_.*_Linux_x86_64\.tar\.gz$|conftest_.*_Linux_arm64\.tar\.gz$'
  [opa]='opa|open-policy-agent/opa|/opa_linux_amd64_static$|/opa_linux_arm64_static$'
  # Conteneurs / registres / sécurité
  [crane]='crane|google/go-containerregistry|go-containerregistry_Linux_x86_64\.tar\.gz$|go-containerregistry_Linux_arm64\.tar\.gz$'
  [dockle]='dockle|goodwithtech/dockle|_Linux-64bit\.deb$|_Linux-ARM64\.deb$'
  [osv_scanner]='osv-scanner|google/osv-scanner|/osv-scanner_linux_amd64$|/osv-scanner_linux_arm64$'
  [nuclei]='nuclei|projectdiscovery/nuclei|nuclei_.*_linux_amd64\.zip$|nuclei_.*_linux_arm64\.zip$'
  # Dev / productivité
  [yq]='yq|mikefarah/yq|/yq_linux_amd64$|/yq_linux_arm64$'
  [gh]='gh|cli/cli|gh_.*_linux_amd64\.deb$|gh_.*_linux_arm64\.deb$'
  [lazygit]='lazygit|jesseduffield/lazygit|lazygit_.*_Linux_x86_64\.tar\.gz$|lazygit_.*_Linux_arm64\.tar\.gz$'
  [lazydocker]='lazydocker|jesseduffield/lazydocker|lazydocker_.*_Linux_x86_64\.tar\.gz$|lazydocker_.*_Linux_arm64\.tar\.gz$'
)

# ---------- Desktop uniquement ----------
t_vscode() {
  echo "code code/add-microsoft-repo boolean false" | debconf-set-selections
  add_apt_repo vscode https://packages.microsoft.com/keys/microsoft.asc \
    "https://packages.microsoft.com/repos/code stable main" && apt_update && apt_install code
}

t_zap() {
  local url file
  url="$(gh_asset_url zaproxy/zaproxy '/ZAP_[0-9.]+_Linux\.tar\.gz$' '/ZAP_[0-9.]+_Linux\.tar\.gz$')"
  [[ -z "$url" ]] && { err "ZAP : archive introuvable"; return 1; }
  file="$TMP_ROOT/$(basename "$url")"
  fetch -o "$file" "$url" || return 1
  gh_verify_checksum zaproxy/zaproxy "$url" "$file" || return 1
  rm -rf /opt/zaproxy && mkdir -p /opt/zaproxy
  tar -xzf "$file" -C /opt/zaproxy --strip-components=1 || return 1
  ln -sf /opt/zaproxy/zap.sh "$BIN_DIR/zap"
  cat > /usr/share/applications/zaproxy.desktop <<'EOF'
[Desktop Entry]
Name=OWASP ZAP
Comment=Scanner de sécurité d'applications web
Exec=/opt/zaproxy/zap.sh
Icon=/opt/zaproxy/zap.ico
Terminal=false
Type=Application
Categories=Development;Security;Network;
EOF
}

# ---------- Complétion bash ----------
t_completions() {
  local d=/etc/bash_completion.d c
  install -d "$d"
  for c in kubectl helm kind k9s argocd cosign trivy grype syft gitleaks tofu kubescape \
           kustomize helmfile flux stern minikube istioctl cilium velero kyverno eksctl oc gh yq crane; do
    command -v "$c" >/dev/null && "$c" completion bash > "$d/$c" 2>/dev/null || rm -f "$d/$c"
  done
  command -v terraform >/dev/null && echo "complete -C $(command -v terraform) terraform tf" > "$d/terraform"
  command -v aws_completer >/dev/null && echo "complete -C $(command -v aws_completer) aws" > "$d/aws"
  command -v packer >/dev/null && echo "complete -C $(command -v packer) packer" > "$d/packer"
  command -v vault >/dev/null && echo "complete -C $(command -v vault) vault" > "$d/vault"
  return 0
}

# ============================================================
#  Sélection par profil
# ============================================================
COMMON_TOOLS=(
  base docker
  # Kubernetes / OpenShift / GitOps
  kubectl helm k9s kubectx kind argocd kubescape oc
  kustomize helmfile flux kubeseal stern minikube istioctl cilium velero
  kubeconform kube_linter popeye kyverno
  # IaC
  hashicorp opentofu terraform_tools terragrunt infracost conftest opa
  # Conteneurs / supply chain / sécurité
  dive hadolint dockle crane trivy grype syft cosign osv_scanner nuclei
  gitleaks trufflehog sops age python_tools
  # Cloud
  awscli aws_extras
  # Dev
  yq gh lazygit lazydocker
)
DESKTOP_TOOLS=(vscode)

TOOLS=("${COMMON_TOOLS[@]}")
[[ "$PROFILE" == "desktop" ]] && TOOLS+=("${DESKTOP_TOOLS[@]}")
[[ "$PROFILE" == "desktop" && "$WITH_ZAP" == "1" ]] && TOOLS+=(zap)
[[ "$WITH_AZURE" == "1" ]] && TOOLS+=(azure)
[[ "$WITH_GCLOUD" == "1" ]] && TOOLS+=(gcloud)
TOOLS+=(completions)
# shellcheck disable=SC2206
[[ -n "$ONLY" ]] && TOOLS=($ONLY)

log "Profil : $PROFILE — $DISTRO_ID $DISTRO_CODENAME ($ARCH) — ${#TOOLS[@]} étapes"
for t in "${TOOLS[@]}"; do
  log "──── $t ────"
  if declare -F "t_$t" >/dev/null; then
    cmd=("t_$t")
  elif [[ -n "${GH_SPEC[$t]:-}" ]]; then
    IFS='|' read -r g_bin g_repo g_rx64 g_rxarm <<<"${GH_SPEC[$t]}"
    cmd=(install_from_github "$g_bin" "$g_repo" "$g_rx64" "$g_rxarm")
  else
    warn "Outil inconnu : $t"; continue
  fi
  if "${cmd[@]}"; then OK_LIST+=("$t"); ok "$t"; else FAIL_LIST+=("$t"); err "$t"; fi
done

# Version installée, utile pour devsecos-check
install -d /usr/local/lib/devsecos
date -u +%Y-%m-%dT%H:%M:%SZ > /usr/local/lib/devsecos/TOOLS_INSTALLED_AT

echo
log "Résumé : ${#OK_LIST[@]} OK, ${#FAIL_LIST[@]} en échec"
((${#FAIL_LIST[@]})) && warn "En échec : ${FAIL_LIST[*]}  →  relance avec : sudo ONLY=\"${FAIL_LIST[*]}\" $0 $PROFILE"
if ((${#FAIL_LIST[@]})) && [[ "$STRICT" == "1" ]]; then exit 1; fi
exit 0
