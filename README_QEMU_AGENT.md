# Code App iOS — Sandboxed QEMU (JIT/TCI) + AI CLIs + Agent Browser

This fork upgrades Code App into a desktop-class VS Code replacement on **non-jailbroken iOS** while strictly preserving the **iOS App Sandbox** (`com.apple.security.app-sandbox = true`).

## What's Added

1. **Sandboxed 64-bit QEMU `aarch64` Linux Runtime** (`CodeApp/Managers/LinuxRuntime/`)
   - `JITDetector.swift`: Detects `CS_DEBUGGED` via `csops(CS_OPS_STATUS)` (StikDebug, TrollStore JIT, SideStore, Xcode) and automatically switches between **QEMU TCG JIT** (`thread=multi,tb-size=256`) and **TCI fallback** without leaving App Sandbox.
   - `QEMUBridge.h` / `QEMUBridge.m`: Dynamic `dlopen`/`dlsym` bridge for `qemu-aarch64-softmmu.framework` (compiles cleanly even before embedding the binary framework).
   - `QEMULinuxEngine.swift` & `QEMUTerminalServiceProvider.swift`: Boots 64-bit Linux `aarch64` with `-cpu max` (full ARMv8.2+ support even on A12), mounts Code App's active sandbox Workspace to `/workspace` via **virtio-9p**, forwards dev ports (`3000`, `5173`, `8080`, `2222`), and streams raw ANSI/PTY I/O directly into Code App's xterm.js `TerminalInstance`.

2. **Native Local Compilation** (`Extensions/LocalExecution/LocalExecutionExtension.swift`)
   - `Cmd+R` / Play button compiles and runs `C`, `C++`, `Rust`, `Go`, `Python`, `Node.js`, `TypeScript`, `Java`, `PHP`, and `Shell` natively inside `/workspace` via QEMU, with automatic fallback to legacy `ios_system` when the VM is stopped.

3. **AI Agent Hub (`claude`, `agy`, `codex`)** (`Extensions/AIAgentService/AIAgentExtension.swift`)
   - New **AI Agents & Linux** Activity Bar sidebar + Status Bar `Linux · JIT/TCI` indicator.
   - One-tap launchers for **Claude Code (`claude`)**, **Antigravity CLI (`agy` Linux arm64)**, and **Codex CLI (`codex`)** with automatic `.code-agent-env.sh` injection (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `HTTP_PROXY`, `CODE_BROWSER_URL`).

4. **Agent-Controllable Built-in Browser** (`CodeApp/Managers/AgentBrowser/AgentBrowserBridge.swift` & `Extensions/AIAgentService/AgentBrowserPanelView.swift`)
   - New `BROWSER` tab right next to `TERMINAL` in the bottom panel.
   - Localhost-only `GCDWebServer` bridge on `127.0.0.1:19222` (reachable from inside QEMU at `http://10.0.2.2:19222`).
   - Gives AI agents full web inspection & E2E testing via `Scripts/code-browser`:
     - `code-browser open http://127.0.0.1:3000`
     - `code-browser dom` (page text + interactive CSS selectors)
     - `code-browser console` (captured `console.log`/`warn`/`error` + uncaught exceptions)
     - `code-browser eval "document.title"`
     - `code-browser click "#submit"` / `code-browser type "#email" "dev@example.com"`
     - `code-browser screenshot` (saves to `/workspace/.code-browser/latest.png` + returns base64 PNG)

## Quick Build & Setup

1. Run `./downloadFrameworks.sh` (existing Code App dependencies) and `./Scripts/downloadQEMUFrameworks.sh` on macOS.
2. Embed `qemu-aarch64-softmmu.framework` (from UTM's iOS arm64 sysroot) into the `Code` target in Xcode (`Embed & Sign`).
3. Build & install on iOS (AltStore / SideStore / TrollStore). Keep App Sandbox enabled; attach **StikDebug** or enable **TrollStore JIT** for full TCG JIT performance.
4. Copy `vmlinuz-lts`, `initramfs-lts`, and your `alpine-aarch64-dev.qcow2` into the Files app under `On My iPhone/iPad -> Code -> LinuxVM/`.
5. Boot the VM from the **AI Agents & Linux** sidebar and run `/workspace/Scripts/linux-guest-init.sh` once inside the Linux terminal.
