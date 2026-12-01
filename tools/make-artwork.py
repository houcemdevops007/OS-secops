#!/usr/bin/env python3
"""
Génère toutes les images du thème Desktop à partir de 3 images sources :
  artwork/source/boot.png       → menu de boot de l'ISO (GRUB + isolinux), GRUB installé, Plymouth
  artwork/source/login.png      → écran de connexion LightDM
  artwork/source/wallpaper.png  → fond d'écran XFCE

Pour changer une image : remplace le fichier source (16:9 conseillé), puis
  python3 tools/make-artwork.py && git add -A && git commit -m "theme" && git push
Prérequis : pip install pillow   (ou apt install python3-pil)
"""
from pathlib import Path
from PIL import Image, ImageEnhance

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "artwork" / "source"
GEN = ROOT / "artwork" / "generated"          # utilisé par build.sh pour les bootloaders de l'ISO
DESK = ROOT / "profiles/desktop/includes.chroot"
BG = DESK / "usr/share/backgrounds/devsecos"
PLY = DESK / "usr/share/plymouth/themes/devsecos"
for d in (GEN, BG, PLY):
    d.mkdir(parents=True, exist_ok=True)


def cover(img, w, h):
    """Redimensionne en remplissant w×h (recadrage centré, sans déformation)."""
    r = max(w / img.width, h / img.height)
    img = img.resize((round(img.width * r), round(img.height * r)), Image.LANCZOS)
    left, top = (img.width - w) // 2, (img.height - h) // 2
    return img.crop((left, top, left + w, top + h))


def darken(img, factor):
    return ImageEnhance.Brightness(img).enhance(factor)


def save(img, path):
    img.convert("RGB").save(path, optimize=True)
    print(f"  ✔ {path.relative_to(ROOT)}  {img.size[0]}x{img.size[1]}")


boot = Image.open(SRC / "boot.png").convert("RGB")
login = Image.open(SRC / "login.png").convert("RGB")
wall = Image.open(SRC / "wallpaper.png").convert("RGB")

print("Boot (ISO) :")
# isolinux (BIOS) impose 640x480 ; image assombrie pour que le menu reste lisible
save(darken(cover(boot, 640, 480), 0.55), GEN / "splash-640x480.png")
# GRUB (UEFI) accepte du 16:9 et le met à l'échelle
save(darken(cover(boot, 1920, 1080), 0.55), GEN / "splash-1920x1080.png")

print("Système installé :")
save(darken(cover(boot, 1920, 1080), 0.55), BG / "grub.png")      # fond du menu GRUB
save(cover(boot, 1920, 1080), PLY / "background.png")             # animation de démarrage
save(cover(login, 1920, 1080), BG / "login.png")                  # LightDM
save(cover(wall, 1920, 1080), BG / "wallpaper.png")               # bureau XFCE

# =====================================================================
#  Installeurs : Calamares (desktop) + bannière de l'installeur Debian
# =====================================================================
import math
from PIL import ImageDraw, ImageFont, ImageFilter

CAL = DESK / "usr/local/lib/devsecos/calamares/branding/devsecos"
DI = ROOT / "installer" / "graphics"
for d in (CAL, DI):
    d.mkdir(parents=True, exist_ok=True)

GREEN, WHITE, MUTED = (0, 230, 160), (236, 243, 247), (170, 190, 200)


def font(size, bold=False):
    names = (["DejaVuSans-Bold.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"] if bold
             else ["DejaVuSans.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"])
    for n in names:
        try:
            return ImageFont.truetype(n, size)
        except OSError:
            pass
    return ImageFont.load_default()


def draw_logo(size):
    """Bouclier + boucle DevOps (infini), transparent."""
    im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    c, s = size / 2, size * 0.42
    pts = [(c, c - s), (c + s * .85, c - s * .62), (c + s * .78, c + s * .25), (c, c + s * 1.0),
           (c - s * .78, c + s * .25), (c - s * .85, c - s * .62)]
    d.polygon(pts, fill=(11, 18, 32, 235), outline=GREEN + (255,), width=max(2, size // 28))
    r = s * 0.56
    for i in range(500):
        t = i / 500 * 2 * math.pi
        k = 1 + math.sin(t) ** 2
        x, y = c + r * math.cos(t) / k, c - s * 0.08 + r * math.sin(t) * math.cos(t) / k
        w = max(1.5, size / 60)
        d.ellipse([x - w, y - w, x + w, y + w], fill=WHITE + (255,))
    w = size / 22
    d.ellipse([c - w, c - s * 0.08 - w, c + w, c - s * 0.08 + w], fill=GREEN + (255,))
    return im


def slide(bg, title, lines, out):
    W, H = 960, 540
    im = darken(cover(bg, W, H), 0.35).convert("RGBA")
    ov = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    od = ImageDraw.Draw(ov)
    od.rounded_rectangle([50, 60, W - 50, H - 60], radius=22, fill=(8, 14, 26, 190), outline=GREEN + (160,), width=2)
    im = Image.alpha_composite(im, ov)
    d = ImageDraw.Draw(im)
    im.alpha_composite(draw_logo(72), (80, 85))
    d.text((170, 98), title, font=font(38, True), fill=WHITE)
    d.line([(170, 152), (420, 152)], fill=GREEN, width=4)
    y = 190
    for ln in lines:
        if ln.startswith("$ "):
            d.text((100, y), ln, font=font(24), fill=GREEN)
        else:
            d.ellipse([100, y + 11, 110, y + 21], fill=GREEN)
            d.text((125, y), ln, font=font(24), fill=WHITE)
        y += 48
    save(im, CAL / out)


print("Calamares :")
logo = draw_logo(256)
logo.save(CAL / "logo.png")
print(f"  ✔ {(CAL / 'logo.png').relative_to(ROOT)}  256x256")
# Image d'accueil : zone logo KHLIFI-H de l'écran de connexion
save(cover(login, 1672, 941).crop((330, 70, 1350, 580)).resize((720, 360), Image.LANCZOS), CAL / "welcome.png")
slide(boot, "Bienvenue dans DevSecOS",
      ["Installation en cours, quelques minutes…", "Un poste prêt pour le DevSecOps,",
       "le cloud et Kubernetes, dès le premier démarrage."], "slide1.png")
slide(login, "Kubernetes & GitOps",
      ["kubectl · Helm · helmfile · Kustomize · k9s", "Argo CD · Flux · OpenShift (oc) · Istio · Cilium",
       "kind · minikube · Velero · Kyverno · kubeconform"], "slide2.png")
slide(wall, "Cloud & Infrastructure as Code",
      ["AWS CLI · eksctl · Google Cloud CLI · Azure CLI", "Terraform · OpenTofu · Terragrunt · Packer",
       "Ansible · tflint · Infracost · Vault · SOPS"], "slide3.png")
slide(boot, "Sécurité intégrée",
      ["Trivy · Grype · Syft · Cosign · Dockle", "Checkov · Semgrep · Gitleaks · TruffleHog · Nuclei",
       "Pare-feu, auditd, fail2ban et AppArmor actifs"], "slide4.png")
slide(login, "Après l'installation",
      ["$ devsecos-check            # état des outils", "$ devsecos-update           # mises à jour",
       "$ sudo devsecos-harden --strict"], "slide5.png")

print("Installeur Debian :")
ban = Image.new("RGB", (800, 75), (9, 15, 27))
bd = ImageDraw.Draw(ban)
for x in range(800):   # léger dégradé
    bd.line([(x, 0), (x, 75)], fill=(9 + x // 80, 15 + x // 40, 27 + x // 30))
bd.line([(0, 72), (800, 72)], fill=GREEN, width=3)
ban.paste(draw_logo(64), (14, 4), draw_logo(64))
bd.text((92, 12), "DevSecOS", font=font(30, True), fill=WHITE)
bd.text((94, 47), "Installation", font=font(15), fill=GREEN)
save(ban, DI / "logo_debian.png")
save(ban, DI / "logo_debian_dark.png")
