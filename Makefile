# DevSecOS — raccourcis de build
# make server | make desktop | make all       → build natif (hôte Debian, sudo)
# make docker-server | make docker-desktop    → build dans un conteneur Debian (tout hôte Linux)
# make test-server | make test-desktop        → démarre l'ISO dans QEMU
SHELL := /bin/bash
conf = $(shell . ./os.conf && echo $$$(1))
OS_SLUG     := $(call conf,OS_SLUG)
OS_VERSION  := $(call conf,OS_VERSION)
ARCH        := $(call conf,ARCH)
ISO_DESKTOP := out/$(OS_SLUG)-$(OS_VERSION)-desktop-$(ARCH).iso
ISO_SERVER  := out/$(OS_SLUG)-$(OS_VERSION)-server-$(ARCH).iso
BUILDER     := devsecos-builder

.PHONY: all desktop server deps docker-image docker-desktop docker-server test-desktop test-server verify-desktop verify-server lint clean-build clean

all: server desktop

deps:
	sudo apt-get update && sudo apt-get install -y live-build debootstrap squashfs-tools xorriso \
	  grub-pc-bin grub-efi-amd64-bin mtools dosfstools syslinux isolinux openssl qemu-system-x86 ovmf

desktop:
	sudo GITHUB_TOKEN=$(GITHUB_TOKEN) ./build.sh desktop

server:
	sudo GITHUB_TOKEN=$(GITHUB_TOKEN) ./build.sh server

docker-image:
	docker build -t $(BUILDER) docker/

docker-desktop docker-server: docker-%: docker-image
	docker run --rm --privileged -e GITHUB_TOKEN=$(GITHUB_TOKEN) \
	  -v $(CURDIR):/work -w /work $(BUILDER) ./build.sh $*

test-desktop test-server: test-%:
	qemu-system-x86_64 -enable-kvm -m 4096 -smp 2 -cpu host \
	  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
	  -cdrom out/$(OS_SLUG)-$(OS_VERSION)-$*-$(ARCH).iso -boot d \
	  -nic user,model=virtio-net-pci,hostfwd=tcp::2222-:22

verify-desktop verify-server: verify-%:
	sudo bash tests/verify-iso.sh out/$(OS_SLUG)-$(OS_VERSION)-$*-$(ARCH).iso $*

lint:
	shellcheck -S warning -x build.sh scripts/*.sh common/hooks/*.hook.chroot installer/*.hook.binary tests/*.sh

clean-build:
	sudo rm -rf build
	@df -h . | tail -1

clean:
	sudo rm -rf build out
