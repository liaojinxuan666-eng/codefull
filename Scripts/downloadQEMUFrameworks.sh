#!/bin/bash
# downloadQEMUFrameworks.sh
# Run on macOS before building Code.xcodeproj to fetch:
#   1. UTM's prebuilt iOS QEMU aarch64 frameworks (Sysroot / qemu-aarch64-softmmu.framework)
#   2. Debian 12 Bookworm (arm64 glibc) nocloud image + QEMU_EFI.fd for Documents/LinuxVM/

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
QEMU_DIR="$ROOT_DIR/Resources/QEMU"
IMG_DIR="$ROOT_DIR/Resources/LinuxVMSeed"

mkdir -p "$QEMU_DIR" "$IMG_DIR"

echo "=== 1. Fetching UTM iOS QEMU Sysroot (arm64) ==="
echo "Download the latest UTM Sysroot-iOS-arm64.tar.gz from:"
echo "  https://github.com/utmapp/UTM/releases"
echo "and extract qemu-aarch64-softmmu.framework (plus QEMU_EFI.fd from share/qemu/edk2-aarch64-code.fd)"
echo "into: $QEMU_DIR"
echo ""

echo "=== 2. Fetch Debian 12 Bookworm (arm64 glibc, passwordless root) ==="
echo "  curl -fL https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-nocloud-arm64.qcow2 \"
echo "    -o "$IMG_DIR/debian-12-nocloud-arm64.qcow2""
echo ""
echo "Copy debian-12-nocloud-arm64.qcow2 and QEMU_EFI.fd into:"
echo "  On My iPhone/iPad -> Code -> LinuxVM/"
