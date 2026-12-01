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
