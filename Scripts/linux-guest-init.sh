#!/bin/sh
# linux-guest-init.sh — Provision 64-bit aarch64 Alpine/Debian guest inside Code App QEMU VM
# Mounts /workspace (virtio-9p), installs native compilers, Node.js, Claude Code, Codex CLI,
# Antigravity CLI hook, and the `code-browser` agent tool.

set -eu

echo "[1/5] Mounting Code App workspace via virtio-9p -> /workspace ..."
mkdir -p /workspace
if ! mountpoint -q /workspace 2>/dev/null; then
    mount -t 9p -o trans=virtio,version=9p2000.L,msize=1048576 workspace /workspace || true
fi

echo "[2/5] Installing native build toolchain & runtimes..."
if command -v apk >/dev/null 2>&1; then
    apk update
    apk add --no-cache \
        bash zsh git curl jq ca-certificates openssh-client \
        clang lld gcc g++ make cmake pkgconf musl-dev \
        python3 py3-pip nodejs npm
elif command -v apt-get >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        bash zsh git curl jq ca-certificates openssh-client \
        clang lld build-essential cmake pkg-config \
        python3 python3-pip nodejs npm
fi

echo "[3/5] Installing Claude Code & OpenAI Codex CLI..."
mkdir -p "$HOME/.npm-global"
npm config set prefix "$HOME/.npm-global"
export PATH="$HOME/.npm-global/bin:/usr/local/bin:$PATH"

npm install -g @anthropic-ai/claude-code @openai/codex || echo "[!] npm global install had warnings; check network/proxy."

echo "[4/5] Installing code-browser CLI into /usr/local/bin/code-browser ..."
if [ -f /workspace/Scripts/code-browser ]; then
    install -m 0755 /workspace/Scripts/code-browser /usr/local/bin/code-browser
fi

echo "[5/5] Writing shell profile for /workspace & Antigravity CLI (agy)..."
cat <<'EOF' >> "$HOME/.profile"
export TERM=xterm-256color
export CODE_BROWSER_URL="http://10.0.2.2:19222"
export PATH="$HOME/.npm-global/bin:$HOME/.local/bin:/usr/local/bin:$PATH"
[ -f /workspace/.code-agent-env.sh ] && . /workspace/.code-agent-env.sh
EOF

echo "Done!"
echo "  - Native compilers: clang, clang++, gcc, g++, cmake, python3, node"
echo "  - AI CLIs:          claude, codex (place Linux arm64 'agy' binary in /usr/local/bin/agy)"
echo "  - Agent Browser:    code-browser open http://127.0.0.1:3000 && code-browser dom"
