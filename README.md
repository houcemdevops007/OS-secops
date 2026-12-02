# DevSecOS — ta distribution Linux DevSecOps

Distribution basée sur **Debian 13 « trixie »**, disponible en deux éditions construites à partir du même code :

| Édition | Usage | Interface | Installeur |
|---|---|---|---|
| **Desktop** | Poste de l'ingénieur DevSecOps et des candidats | GNOME 48 (thème sombre, accent vert, dock) | Calamares (+ Debian Installer en secours) |
| **Server** | VM Proxmox, bare-metal, runners CI, bastions | Console uniquement | Live + Debian Installer texte |

Les deux ISO sont **hybrides** (DVD/clé USB) et démarrent en **BIOS et UEFI**. On peut les tester en mode live avant de les installer.

---

## 🧰 Outils inclus (identiques sur Desktop et Server)

| Catégorie | Outils |
|---|---|
| **Cloud** | AWS CLI v2, eksctl, Session Manager plugin, Google Cloud CLI (+ plugin GKE), Azure CLI |
| **Kubernetes** | kubectl, Helm, helmfile, Kustomize, k9s, kubectx/kubens, stern, kind, minikube, popeye |
| **OpenShift** | oc |
| **GitOps / mesh / réseau** | Argo CD CLI, Flux, Istio (istioctl), Cilium CLI, Velero, kubeseal |
| **Politiques / conformité K8s** | Kubescape, Kyverno CLI, kube-linter, kubeconform, OPA, Conftest |
| **IaC** | Terraform, OpenTofu, Terragrunt, Packer, Ansible, tflint, terraform-docs, Infracost |
| **Conteneurs** | Docker CE + Buildx + Compose, Podman, Buildah, Skopeo, crane, dive, lazydocker |
| **Supply chain** | Trivy, Grype, Syft (SBOM), Cosign, Dockle, hadolint, osv-scanner |
| **SAST / IaC scan / secrets** | Checkov, Semgrep, Bandit, cfn-lint, ansible-lint, yamllint, pre-commit, Gitleaks, TruffleHog |
| **Secrets** | Vault CLI, SOPS, age |
| **Pentest / audit** | Nuclei, nmap, tcpdump, Lynis, rkhunter, chkrootkit, AIDE, ClamAV |
| **Dev** | git, gh, lazygit, yq, jq, Python 3, pipx, make, shellcheck, tmux, vim, zsh, fzf, ripgrep, bat, httpie, direnv |
| **Clients BDD** | psql, mysql/mariadb, redis-cli |

**En plus sur le Desktop** : VS Code, OWASP ZAP, Wireshark, Zenmap, sqlmap, Nikto, Firefox, Chromium, KeePassXC, Remmina, virt-manager.

Les outils publiés sur GitHub sont toujours installés dans leur **dernière version**, avec **vérification SHA256** quand le projet publie ses sommes de contrôle. Les autres viennent des dépôts APT officiels signés (Docker, HashiCorp, Google Cloud, Microsoft) ou des sites officiels (`dl.k8s.io`, `get.helm.sh`, AWS, miroir OpenShift).
Pour ne pas installer Azure ou GCP : `WITH_AZURE=0` / `WITH_GCLOUD=0`.

## 🛡️ Sécurité intégrée

**Baseline (appliquée dans l'ISO)** :
- sysctl durci (kptr/dmesg restrict, ptrace, BPF, redirects, rp_filter, syncookies…)
- modules noyau inutiles bloqués (cramfs, hfs, dccp, sctp…)
- SSH : root interdit, 3 tentatives max, bannière légale. SSH est désactivé par défaut sur le desktop.
- UFW : tout le trafic entrant est refusé. Seul SSH est autorisé sur le serveur.
- fail2ban (sshd), auditd (identités, sudo, SSH, Docker, cron, modules), AppArmor
- mises à jour de sécurité automatiques (unattended-upgrades)
- core dumps désactivés, journald persistant
- Docker : `no-new-privileges`, rotation des logs, `live-restore`

**Strict (à lancer après l'installation, une fois ta clé SSH déposée)** :
```bash
sudo devsecos-harden server --strict
```
Ce mode active SSH par clé uniquement, une politique de mots de passe à 14 caractères minimum, umask 027, le verrouillage des comptes système et initialise les bases AIDE et rkhunter. Termine ensuite par `sudo lynis audit system`.

> ⚠️ Docker publie ses ports **en contournant UFW** (règles iptables propres). Sur un serveur exposé, publie tes ports sur `127.0.0.1` ou utilise la chaîne `DOCKER-USER`.

---

## 🏗️ Construire les ISO

### Option A — Hôte Debian 12/13 (VM Proxmox conseillée)
```bash
git clone https://github.com/houcemdevops007/OS-secops.git && cd OS-secops
make deps          # installe live-build, xorriso, qemu…
make server        # → out/devsecos-1.0-server-amd64.iso
make desktop       # → out/devsecos-1.0-desktop-amd64.iso
```

### Option B — Docker, sur n'importe quel Linux x86_64
```bash
make docker-server
make docker-desktop
```
> N'utilise pas le `live-build` d'Ubuntu : c'est une ancienne version incompatible. Le conteneur `debian:trixie` évite ce problème.
> Sur un Mac Apple Silicon, construis plutôt sur ton Proxmox ou via la CI GitHub.

### Option C — GitHub Actions
Pousse le dépôt sur GitHub, puis va dans **Actions → Build DevSecOS ISO → Run workflow**. Les ISO sont disponibles en artefacts pendant 7 jours. Un tag `v*` déclenche aussi le build.

**Durée / taille indicatives** : Server ≈ 20-30 min et environ 1,5 Go. Desktop ≈ 40-60 min et environ 3 Go. Prévois au moins 20 Go de disque libre.

**Limite GitHub** : sans jeton, l'API GitHub autorise 60 appels par heure. Si tu enchaînes les builds :
```bash
export GITHUB_TOKEN=ghp_xxx   # le jeton est supprimé de l'image par le hook, il ne finit jamais dans l'ISO
make server
```

## ✅ Vérification automatique de l'ISO

```bash
make verify-desktop      # ou verify-server
```
`tests/verify-iso.sh` inspecte l'ISO sans la démarrer : rapport du build, identité, services (SSH, UFW, fail2ban, premier démarrage), outils, GNOME/GDM/Plymouth/Calamares, menus de boot, préconfiguration de l'installeur. La CI GitHub l'exécute après chaque build.

## 🧪 Tester

```bash
make test-server     # QEMU/KVM, SSH redirigé sur localhost:2222
make test-desktop
```
Mode live : utilisateur **`secops`**, mot de passe **`live`**.

Sur **Proxmox** : envoie l'ISO dans `local → ISO Images`, puis crée une VM avec BIOS `OVMF (UEFI)`, machine `q35`, 2 vCPU et 4 Go de RAM (8 Go pour le desktop). Le `qemu-guest-agent` est déjà inclus dans l'édition server.

Une fois le système démarré :
```bash
devsecos-check       # état et version de chaque outil + services de sécurité
devsecos-update      # met à jour tous les outils DevSecOps
```

---

## 💿 Installation

| | Desktop | Server |
|---|---|---|
| Installeur | **Calamares** (icône « Installer DevSecOS » sur le bureau live) + installeur Debian graphique en secours | Installeur Debian (texte), préconfiguré |
| Design | Logo, couleurs DevSecOS, diaporama pendant la copie (`artwork/` → `tools/make-artwork.py`) | Bannière DevSecOS (installeur graphique) |
| Questions posées | langue (FR par défaut), clavier, disque (chiffrement LUKS en option), utilisateur | nom de machine, utilisateur, disque, méthode (LVM / LVM chiffré / manuel), confirmation |
| LVM | non (partitions simples, chiffrement possible) | **oui** (VG `devsecos-vg`), chiffré en option |
| Automatique | — | entrée **« Installation automatique - EFFACE LE DISQUE »** |

Menu de boot traduit sur les deux éditions : « Essayer DevSecOS », « Installer DevSecOS », « Options d’installation avancées »…

### Installation automatique du Server
1. (Conseillé) copie `server/authorized_keys.example` en `server/authorized_keys` et mets-y ta clé publique (fichier ignoré par git).
2. Choisis le mot de passe initial dans `os.conf` (`SERVER_AUTO_PASSWORD`, changement forcé à la 1re connexion).
3. `make server`, puis au boot choisis **Installation automatique** : aucun écran, le premier disque est effacé et installé en LVM.
4. Connexion : `ssh devsecops@<ip>` (clé), ou mot de passe initial à changer.

> ⚠️ Cette entrée efface le premier disque sans confirmation : réserve-la aux VM et serveurs dédiés.

Les réponses de l'installeur Debian sont dans `installer/preseed.cfg` (communes) et `installer/server-auto.cfg` (automatique).

## 🎨 Personnaliser

| Je veux… | Fichier |
|---|---|
| Changer le nom, la version, la locale ou le fuseau horaire | `os.conf` |
| Ajouter un paquet Debian indispensable | `common/package-lists/*.list.chroot` ou `profiles/<édition>/package-lists/` |
| Ajouter un paquet « si disponible » | `packages/*.optional` (les paquets absents sont ignorés) |
| Ajouter un outil GitHub | une fonction `t_monoutil` dans `scripts/install-devsecops-tools.sh` + l'ajouter à `COMMON_TOOLS` ou `DESKTOP_TOOLS` |
| Ajouter des fichiers dans l'OS | `common/includes.chroot/` ou `profiles/<édition>/includes.chroot/` (arborescence copiée telle quelle) |
| Changer les images (boot, connexion, bureau) | remplace `artwork/source/{boot,login,wallpaper}.png` puis `python3 tools/make-artwork.py` |
| Activer Azure / GCP | `WITH_AZURE=1 WITH_GCLOUD=1` (dans le hook ou via `devsecos-update`) |

### Réutiliser sans ISO
Le script d'outillage fonctionne aussi sur une **Debian ou Ubuntu existante** (EC2, VM, WSL) :
```bash
sudo ./scripts/install-devsecops-tools.sh desktop        # ou server
sudo ONLY="trivy k9s" ./scripts/install-devsecops-tools.sh server   # seulement certains outils
sudo ./scripts/harden.sh server
```

## 🎨 Thème graphique (Desktop)

| Écran | Image source | Où elle apparaît |
|---|---|---|
| Menu de boot de l'ISO | `artwork/source/boot.png` | GRUB (UEFI) et isolinux (BIOS, recadré en 640x480), assombrie pour la lisibilité du menu |
| Démarrage du système | `artwork/source/boot.png` | Menu GRUB du système installé et animation Plymouth (barre de progression, saisie LUKS) |
| Écran de connexion | `artwork/source/login.png` | GDM (thème gnome-shell recompilé, voir `scripts/gdm-background.sh`) + écran de verrouillage |
| Bureau | `artwork/source/wallpaper.png` | Fond d'écran GNOME par défaut (`99_devsecos.gschema.override`) |

Réglages GNOME par défaut (fond, thème sombre, accent vert, dock en bas, favoris) : `profiles/desktop/includes.chroot/usr/share/glib-2.0/schemas/99_devsecos.gschema.override`.
Après une mise à jour de gnome-shell, réappliquer le fond de connexion : `sudo /usr/local/lib/devsecos/gdm-background.sh`.

## 📁 Arborescence
```
devsecos/
├── os.conf                      # identité de la distrib
├── build.sh                     # build live-build (desktop|server)
├── Makefile                     # raccourcis (build, docker, test, lint)
├── common/
│   ├── package-lists/           # paquets communs indispensables
│   ├── hooks/                   # scripts exécutés dans l'image pendant le build
│   └── includes.chroot/         # fichiers communs (aliases shell…)
├── profiles/
│   ├── desktop/                 # XFCE, outils graphiques, fond d'écran, greeter
│   └── server/                  # SSH, qemu-guest-agent, chrony
├── packages/*.optional          # paquets installés s'ils existent
├── scripts/
│   ├── lib.sh                   # fonctions (APT, GitHub + SHA256, pipx)
│   ├── install-devsecops-tools.sh
│   ├── harden.sh                # baseline / --strict
│   ├── branding.sh              # os-release, motd, GRUB, fond d'écran
│   └── devsecos-check.sh
├── docker/Dockerfile            # conteneur de build Debian
└── .github/workflows/build-iso.yml
```

## 🔧 Dépannage
- **Le build échoue sur un paquet** : regarde `out/build-<édition>.log`. Si ce paquet n'existe pas dans trixie, déplace-le dans `packages/*.optional`.
- **Un outil manque après le build** : le résumé du hook liste les outils en échec. Lance `sudo ONLY="outil" devsecos-update`.
- **Rebuild propre** : `sudo ./build.sh server --clean`.
- **Exiger que tout réussisse** (CI) : `STRICT=1` dans le hook `common/hooks/0100-devsecos.hook.chroot`.

## 🗺️ Pistes d'évolution
- Preseed pour une installation serveur 100 % automatique (partitionnement LVM chiffré)
- Image cloud / AMI AWS via Packer à partir du même script d'outillage
- Rapport CIS automatisé (OpenSCAP) et SBOM de l'ISO elle-même (Syft), signé avec Cosign
- Thème XFCE et icônes personnalisés
