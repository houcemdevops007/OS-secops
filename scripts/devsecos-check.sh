#!/usr/bin/env bash
# devsecos-check — affiche l'état et la version des outils DevSecOS
G=$'\e[32m'; R=$'\e[31m'; D=$'\e[2m'; N=$'\e[0m'

cat /etc/devsecos-release 2>/dev/null
echo "${D}Outils installés le : $(cat /usr/local/lib/devsecos/TOOLS_INSTALLED_AT 2>/dev/null || echo '?')${N}"

check() { # check <catégorie> <commande> <args version...>
  local cat="$1" cmd="$2"; shift 2
  if command -v "$cmd" >/dev/null 2>&1; then
    printf "  ${G}✔${N} %-12s %-16s %s\n" "$cat" "$cmd" "$("$cmd" "$@" 2>&1 | head -1 | cut -c1-60)"
  else
    printf "  ${R}✘${N} %-12s %-16s ${D}absent${N}\n" "$cat" "$cmd"
  fi
}

echo
check Conteneurs docker      --version
check Conteneurs dive        --version
check Conteneurs hadolint    --version
check Kubernetes kubectl     version --client
check Kubernetes helm        version --short
check Kubernetes k9s         version --short
check Kubernetes kubectx     --help
check Kubernetes kind        version
check Kubernetes argocd      version --client --short
check Kubernetes kubescape   version
check Kubernetes oc          version --client
check Kubernetes kustomize   version
check Kubernetes helmfile    --version
check Kubernetes flux        --version
check Kubernetes kubeseal    --version
check Kubernetes stern       --version
check Kubernetes minikube    version --short
check Kubernetes istioctl    version --remote=false
check Kubernetes cilium      version --client
check Kubernetes velero      version --client-only
check Kubernetes kubeconform -v
check Kubernetes kube-linter version
check Kubernetes popeye      version
check Kubernetes kyverno     version
check IaC        terraform   version
check IaC        tofu        version
check IaC        tflint      --version
check IaC        terraform-docs --version
check IaC        packer      version
check IaC        ansible     --version
check IaC        terragrunt  --version
check IaC        infracost   --version
check IaC        conftest    --version
check IaC        opa         version
check Secrets    vault       version
check Secrets    sops        --version
check Secrets    age         --version
check Sécurité   trivy       --version
check Sécurité   grype       version
check Sécurité   syft        version
check Sécurité   cosign      version
check Sécurité   gitleaks    version
check Sécurité   trufflehog  --version
check Sécurité   checkov     --version
check Sécurité   semgrep     --version
check Sécurité   dockle      --version
check Sécurité   osv-scanner --version
check Sécurité   nuclei      -version
check Conteneurs crane       version
check Conteneurs podman      --version
check Sécurité   lynis       --version
check Sécurité   nmap        --version
check Cloud      aws         --version
check Cloud      az          version
check Cloud      gcloud      --version
check Cloud      eksctl      version
check Cloud      session-manager-plugin --version
check Dev        gh          --version
check Dev        yq          --version
check Dev        lazygit     --version
check Dev        lazydocker  --version
check Desktop    code        --version
if [[ -x /opt/zaproxy/zap.sh ]]; then
  printf "  ${G}✔${N} %-12s %-16s %s\n" Desktop zap "$(ls /opt/zaproxy/zap-*.jar 2>/dev/null | sed 's/.*zap-//;s/\.jar//' | head -1)"
else
  printf "  ${R}✘${N} %-12s %-16s ${D}absent${N}\n" Desktop zap
fi

echo
echo "${D}Sécurité système :${N}"
for s in ufw fail2ban auditd apparmor; do
  state="$(systemctl is-active "$s" 2>/dev/null)"
  [[ "$state" == "active" ]] && c=$G || c=$R
  printf "  %-10s ${c}%s${N}\n" "$s" "${state:-inconnu}"
done
