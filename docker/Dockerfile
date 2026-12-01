# Conteneur de build : live-build "Debian" (celui d'Ubuntu est une ancienne version incompatible)
FROM debian:trixie
RUN apt-get update && apt-get install -y --no-install-recommends \
      live-build debootstrap squashfs-tools xorriso mtools dosfstools \
      grub-pc-bin grub-efi-amd64-bin grub-efi-amd64-signed shim-signed \
      syslinux syslinux-common isolinux ca-certificates curl gnupg jq make openssl \
      cpio zstd initramfs-tools-core \
  && rm -rf /var/lib/apt/lists/*
WORKDIR /work
