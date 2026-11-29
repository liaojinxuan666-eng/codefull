#!/bin/sh
# linux-guest-init.sh — Provision 64-bit aarch64 Alpine/Debian guest inside Code App QEMU VM
# Ensures Node.js >= 22 LTS (required by Claude Code >= 20), native compilers,
# Claude Code, Codex CLI, Antigravity CLI hook, and `code-browser`.

set -eu

echo "[1/5] Mounting Code App workspace via virtio-9p -> /workspace ..."
mkdir -p /workspace
if ! mountpoint -q /workspace 2>/dev/null; then
    mount -t 9p -o trans=virtio,version=9p2000.L,msize=1048576 workspace /workspace || true
fi

echo "[2/5] Installing native compilers & Node.js 22 LTS (required by Claude Code)..."
if command -v apk >/dev/null 2>&1; then
    apk update
    apk add --no-cache \
        bash zsh git curl jq ca-certificates openssh-client \
        clang lld gcc g++ make cmake pkgconf musl-dev \
        python3 py3-pip nodejs npm
elif command -v apt-get >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        bash zsh git curl jq ca-certificates openssh-client gnupg \
        clang lld build-essential cmake pkg-config \
        python3 python3-pip
    # Install Node.js 22 LTS via NodeSource on Debian/Ubuntu (system apt often ships Node 18)
    NODE_MAJOR=$(node -v 2>/dev/null | sed 's/^v//' | cut -d. -f1 || echo 0)
    if [ "${NODE_MAJOR:-0}" -lt 20 ]; then
        curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
        DEBIAN_FRONTEND=noninteractive apt-get install -y nodejs
    fi
fi

echo "Node version: $(node -v) (npm $(npm -v))"
NODE_MAJOR=$(node -v | sed 's/^v//' | cut -d. -f1)
if [ "$NODE_MAJOR" -lt 20 ]; then
    echo "[!] Warning: Node.js $NODE_MAJOR is below v20. Upgrade to Alpine 3.21+ or Node 22 LTS for Claude Code."
fi

echo "[3/5] Installing Claude Code & OpenAI Codex CLI..."
mkdir -p "$HOME/.npm-global"
npm config set prefix "$HOME/.npm-global"
export PATH="$HOME/.npm-global/bin:/usr/local/bin:$PATH"

npm install -g @anthropic-ai/claude-code @openai/codex || echo "[!] npm global install had warnings; check network/proxy."

echo "[4/5] Installing code-browser CLI into /usr/local/bin/code-browser ..."
for cand in /workspace/Scripts/code-browser /workspace/LinuxVM/code-browser; do
    if [ -f "$cand" ]; then
        install -m 0755 "$cand" /usr/local/bin/code-browser
        break
    fi
done

echo "[5/5] Writing shell profile for /workspace & Antigravity CLI (agy)..."
cat <<'EOF' >> "$HOME/.profile"
export TERM=xterm-256color
export CODE_BROWSER_URL="http://10.0.2.2:19222"
export PATH="$HOME/.npm-global/bin:$HOME/.local/bin:/usr/local/bin:$PATH"
[ -f /workspace/.code-agent-env.sh ] && . /workspace/.code-agent-env.sh
EOF

echo "Done! Node $(node -v) ready for claude / codex / agy + native clang/gcc."
