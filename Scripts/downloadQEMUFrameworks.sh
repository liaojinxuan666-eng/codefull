#!/bin/bash
# downloadQEMUFrameworks.sh
# Run on macOS before building Code.xcodeproj to fetch:
#   1. UTM's prebuilt iOS QEMU aarch64 frameworks (Sysroot / qemu-aarch64-softmmu.framework)
#   2. Alpine Linux aarch64 virt kernel + initramfs for Documents/LinuxVM/

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
QEMU_DIR="$ROOT_DIR/Resources/QEMU"
IMG_DIR="$ROOT_DIR/Resources/LinuxVMSeed"

mkdir -p "$QEMU_DIR" "$IMG_DIR"

echo "=== 1. Fetching UTM iOS QEMU Sysroot (arm64) ==="
echo "Download the latest UTM Sysroot-iOS-arm64.tar.gz from:"
echo "  https://github.com/utmapp/UTM/releases"
echo "and extract qemu-aarch64-softmmu.framework (and its dependent dylib frameworks)"
echo "into: $QEMU_DIR"
echo "Then in Xcode -> Code target -> General -> Frameworks, Libraries, and Embedded Content:"
echo "add qemu-aarch64-softmmu.framework as 'Embed & Sign'."
echo ""

echo "=== 2. Optional: Fetch Alpine Linux aarch64 virt kernel & initramfs ==="
ALPINE_VER="3.21"
ALPINE_BASE="https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VER}/releases/aarch64/netboot"
echo "Run these commands to download Alpine ${ALPINE_VER} aarch64 kernel/initramfs:"
echo "  curl -fL ${ALPINE_BASE}/vmlinuz-virt -o \"$IMG_DIR/vmlinuz-lts\""
echo "  curl -fL ${ALPINE_BASE}/initramfs-virt -o \"$IMG_DIR/initramfs-lts\""
echo ""
echo "Place vmlinuz-lts, initramfs-lts, and your alpine-aarch64-dev.qcow2 inside"
echo "Code App's On My iPhone/iPad -> Code -> LinuxVM/ directory (App Sandbox Documents/LinuxVM/)."
