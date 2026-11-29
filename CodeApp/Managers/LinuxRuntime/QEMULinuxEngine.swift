//
//  QEMULinuxEngine.swift
//  Code
//
//  Sandboxed 64-bit Linux (aarch64) VM controller backed by QEMU TCG JIT / TCI.
//  Mounts the active Code App workspace at /workspace via virtio-9p and exposes
//  host dev-server ports + the Agent Browser Bridge (10.0.2.2:19222).
//

import Combine
import Foundation

struct QEMUPortForward: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var hostPort: Int
    var guestPort: Int
    var label: String
}

struct QEMUVMConfig: Codable, Equatable {
    var memoryMB: Int = JITDetector.shared.recommendedMemoryMB
    var cpuCores: Int = JITDetector.shared.recommendedCores
    var uefiFirmwareFilename: String = "QEMU_EFI.fd"
    var kernelFilename: String = "vmlinuz-lts"
    var initrdFilename: String = "initramfs-lts"
    var rootfsFilename: String = "debian-12-nocloud-arm64.qcow2"
    var extraKernelArgs: String = "console=ttyAMA0,115200 root=/dev/vda rw"
    var autoStartOnLaunch: Bool = false
    var preferLinuxTerminal: Bool = true
    var browserBridgePort: Int = 19222
    var portForwards: [QEMUPortForward] = [
        QEMUPortForward(hostPort: 3000, guestPort: 3000, label: "Web / Next.js"),
        QEMUPortForward(hostPort: 5173, guestPort: 5173, label: "Vite Dev"),
        QEMUPortForward(hostPort: 8080, guestPort: 8080, label: "HTTP Alt"),
        QEMUPortForward(hostPort: 2222, guestPort: 22, label: "Guest SSH"),
    ]
}

enum QEMUVMState: Equatable {
    case stopped
    case starting
    case running
    case error(String)

    var label: String {
        switch self {
        case .stopped: return "Stopped"
        case .starting: return "Booting..."
        case .running: return "Running"
        case .error(let msg): return "Error: \(msg)"
        }
    }

    var isActive: Bool {
        if case .running = self { return true }
        if case .starting = self { return true }
        return false
    }
}

final class QEMULinuxEngine: ObservableObject {
    static let shared = QEMULinuxEngine()

    @Published var state: QEMUVMState = .stopped
    @Published var config: QEMUVMConfig {
        didSet { saveConfig() }
    }
    @Published private(set) var logs: [String] = []
    @Published private(set) var activeWorkspaceURL: URL?
    @Published var isDownloadingImages: Bool = false
    @Published var downloadStatus: String = ""

    let bridge = QEMUBridge()
    private(set) var consoleSocketPath: String = ""
    private(set) var qmpSocketPath: String = ""

    private let configKey = "qemu.linux.vm.config.v1"

    /// Sandbox directory holding kernel, initrd, and qcow2/raw rootfs images.
    var vmStorageDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("LinuxVM", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    var uefiURL: URL { vmStorageDirectory.appendingPathComponent(config.uefiFirmwareFilename) }
    var kernelURL: URL { vmStorageDirectory.appendingPathComponent(config.kernelFilename) }
    var initrdURL: URL { vmStorageDirectory.appendingPathComponent(config.initrdFilename) }
    var rootfsURL: URL { vmStorageDirectory.appendingPathComponent(config.rootfsFilename) }

    var hasUEFIFirmware: Bool { FileManager.default.fileExists(atPath: uefiURL.path) }
    var hasDirectKernel: Bool { FileManager.default.fileExists(atPath: kernelURL.path) }

    var hasRequiredImages: Bool {
        FileManager.default.fileExists(atPath: rootfsURL.path)
            && (hasUEFIFirmware || hasDirectKernel)
    }

    var isFrameworkAvailable: Bool {
        QEMUBridge.isFrameworkAvailable
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: configKey),
            let decoded = try? JSONDecoder().decode(QEMUVMConfig.self, from: data)
        {
            self.config = decoded
        } else {
            self.config = QEMUVMConfig()
        }
        JITDetector.shared.startMonitoring()
        ensureVMStorageDirectoryPrepared()
    }


    /// Creates Documents/LinuxVM/ immediately with README & guest init script so it is visible in the iOS Files app.
    func ensureVMStorageDirectoryPrepared() {
        let dir = vmStorageDirectory
        let readmeURL = dir.appendingPathComponent("README.txt")
        if !FileManager.default.fileExists(atPath: readmeURL.path) {
            let text = """
            Code App QEMU aarch64 LinuxVM Directory
            =======================================
            Recommended 64-bit Debian 12 (arm64 glibc — full compatibility for agy, claude, codex):
              1. debian-12-nocloud-arm64.qcow2  (passwordless root, tap download in Terminal-Only Mode)
              2. QEMU_EFI.fd                    (ARM64 UEFI firmware, or provide vmlinuz-lts + initramfs-lts)

            After booting, log in as root (no password) and run:
              mkdir -p /workspace && mount -t 9p -o trans=virtio,version=9p2000.L workspace /workspace
              sh /workspace/LinuxVM/linux-guest-init.sh
            """
            try? text.write(to: readmeURL, atomically: true, encoding: .utf8)
        }

        let initScriptURL = dir.appendingPathComponent("linux-guest-init.sh")
        if !FileManager.default.fileExists(atPath: initScriptURL.path) {
            let initScript = """
            #!/bin/sh
            set -eu
            mkdir -p /workspace
            mount -t 9p -o trans=virtio,version=9p2000.L,msize=1048576 workspace /workspace 2>/dev/null || true
            if command -v apk >/dev/null 2>&1; then
                apk update && apk add --no-cache bash zsh git curl jq ca-certificates clang lld gcc g++ make cmake musl-dev python3 py3-pip nodejs npm
            elif command -v apt-get >/dev/null 2>&1; then
                apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y bash zsh git curl jq ca-certificates clang lld build-essential cmake python3 python3-pip
                curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && apt-get install -y nodejs
            fi
            mkdir -p "$HOME/.npm-global" && npm config set prefix "$HOME/.npm-global"
            export PATH="$HOME/.npm-global/bin:/usr/local/bin:$PATH"
            npm install -g @anthropic-ai/claude-code @openai/codex || true
            echo "Ready! Node $(node -v)"
            """
            try? initScript.write(to: initScriptURL, atomically: true, encoding: .utf8)
        }
    }

    /// Downloads official Debian 12 Bookworm (arm64 glibc, nocloud) qcow2 directly into Documents/LinuxVM/.
    @MainActor
    func downloadDebianArm64Image() async {
        guard !isDownloadingImages else { return }
        ensureVMStorageDirectoryPrepared()
        isDownloadingImages = true
        downloadStatus = "Downloading debian-12-nocloud-arm64.qcow2 (glibc)..."
        defer { isDownloadingImages = false }

        let urlStr = "https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-nocloud-arm64.qcow2"
        guard let url = URL(string: urlStr) else { return }
        do {
            let (tmpURL, resp) = try await URLSession.shared.download(from: url)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                downloadStatus = "HTTP \(http.statusCode) downloading Debian 12 arm64 image"
                return
            }
            if FileManager.default.fileExists(atPath: rootfsURL.path) {
                try? FileManager.default.removeItem(at: rootfsURL)
            }
            try FileManager.default.moveItem(at: tmpURL, to: rootfsURL)
            downloadStatus = "Downloaded debian-12-nocloud-arm64.qcow2 to Documents/LinuxVM/."
        } catch {
            downloadStatus = "Download failed: \(error.localizedDescription)"
        }
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: configKey)
        }
    }

    func appendLog(_ line: String) {
        DispatchQueue.main.async {
            self.logs.append(line)
            if self.logs.count > 300 {
                self.logs.removeFirst(self.logs.count - 300)
            }
        }
    }

    func updateWorkspace(_ url: URL) {
        DispatchQueue.main.async {
            self.activeWorkspaceURL = url
        }
    }

    /// Writes a helper environment script inside the shared workspace so guest shells
    /// and AI CLIs automatically discover the Agent Browser Bridge and API variables.
    func syncAgentEnvFile(envVars: [String: String]) {
        guard let ws = activeWorkspaceURL, ws.isFileURL else { return }
        let envFile = ws.appendingPathComponent(".code-agent-env.sh")
        var lines = [
            "#!/bin/sh",
            "# Auto-generated by Code App (QEMU Agent Runtime)",
            "export TERM=xterm-256color",
            "export CODE_BROWSER_URL=\"http://10.0.2.2:\(config.browserBridgePort)\"",
            "export CODE_WORKSPACE=\"/workspace\"",
            "export PATH=\"/usr/local/bin:/usr/bin:/bin:$HOME/.local/bin:$HOME/.npm-global/bin:$PATH\"",
        ]
        for (key, value) in envVars.sorted(by: { $0.key < $1.key }) where !value.isEmpty {
            let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
            lines.append("export \(key)='\(escaped)'")
        }
        let content = lines.joined(separator: "\n") + "\n"
        try? content.write(to: envFile, atomically: true, encoding: .utf8)
    }

    func buildQEMUArguments(workspaceURL: URL) -> [String] {
        let jitActive = JITDetector.shared.refresh()
        let sessionID = UUID().uuidString.prefix(8)
        let tmpDir = NSTemporaryDirectory()
        consoleSocketPath = (tmpDir as NSString).appendingPathComponent("code-qemu-con-\(sessionID).sock")
        qmpSocketPath = (tmpDir as NSString).appendingPathComponent("code-qemu-qmp-\(sessionID).sock")
        unlink(consoleSocketPath)
        unlink(qmpSocketPath)

        // TCG JIT vs TCI fallback
        let accelArg =
            jitActive
            ? "tcg,tb-size=256,thread=multi"
            : "tcg,tb-size=64,thread=single"

        // SLIRP user-mode networking (100% App Sandbox compatible)
        let hostfwds = config.portForwards.map {
            "hostfwd=tcp:127.0.0.1:\($0.hostPort)-:\($0.guestPort)"
        }.joined(separator: ",")
        let netdevArg = hostfwds.isEmpty ? "user,id=net0" : "user,id=net0,\(hostfwds)"

        let rootfsFormat = rootfsURL.pathExtension.lowercased() == "qcow2" ? "qcow2" : "raw"

        var args: [String] = [
            "qemu-system-aarch64",
            "-M", "virt,highmem=off",
            "-cpu", "max",
            "-accel", accelArg,
            "-m", "\(config.memoryMB)",
            "-smp", "\(config.cpuCores)",
            "-nographic",
        ]

        if hasUEFIFirmware {
            args += ["-bios", uefiURL.path]
        } else {
            args += ["-kernel", kernelURL.path]
            if FileManager.default.fileExists(atPath: initrdURL.path) {
                args += ["-initrd", initrdURL.path]
            }
            args += ["-append", config.extraKernelArgs]
        }

        args += [
            "-drive", "file=\(rootfsURL.path),format=\(rootfsFormat),if=virtio,cache=writeback",
            "-fsdev", "local,id=ws0,path=\(workspaceURL.path),security_model=none",
            "-device", "virtio-9p-pci,fsdev=ws0,mount_tag=workspace",
            "-netdev", netdevArg,
            "-device", "virtio-net-pci,netdev=net0",
            "-chardev", "socket,id=con0,path=\(consoleSocketPath),server=on,wait=off",
            "-serial", "chardev:con0",
            "-qmp", "unix:\(qmpSocketPath),server=on,wait=off",
        ]

        return args
    }

    func start(workspaceURL: URL) {
        updateWorkspace(workspaceURL)
        guard !state.isActive else { return }

        guard isFrameworkAvailable else {
            let msg = "QEMU framework not embedded. Run Scripts/downloadQEMUFrameworks.sh and embed qemu-aarch64-softmmu.framework."
            appendLog("[QEMU] \(msg)")
            DispatchQueue.main.async { self.state = .error(msg) }
            return
        }

        guard hasRequiredImages else {
            let msg = "Missing Linux images in Documents/LinuxVM/ (\(config.kernelFilename) & \(config.rootfsFilename))."
            appendLog("[QEMU] \(msg)")
            DispatchQueue.main.async { self.state = .error(msg) }
            return
        }

        let args = buildQEMUArguments(workspaceURL: workspaceURL)
        appendLog("[QEMU] Mode: \(JITDetector.shared.executionMode.rawValue) | RAM: \(config.memoryMB)MB | Cores: \(config.cpuCores)")
        appendLog("[QEMU] Workspace 9p mount: \(workspaceURL.path) -> /workspace")

        DispatchQueue.main.async {
            self.state = .starting
        }

        do {
            try bridge.start(
                withArguments: args,
                onLog: { [weak self] line in
                    self?.appendLog(line)
                },
                onExit: { [weak self] code in
                    self?.appendLog("[QEMU] Exited with code \(code)")
                    DispatchQueue.main.async {
                        self?.state = .stopped
                    }
                }
            )
            DispatchQueue.main.async {
                self.state = .running
            }
        } catch {
            let errMsg = error.localizedDescription
            appendLog("[QEMU] Error: \(errMsg)")
            DispatchQueue.main.async {
                self.state = .error(errMsg)
            }
        }
    }

    func stop() {
        guard state.isActive else { return }
        sendQMPQuit()
        bridge.stop()
        if !consoleSocketPath.isEmpty { unlink(consoleSocketPath) }
        if !qmpSocketPath.isEmpty { unlink(qmpSocketPath) }
        DispatchQueue.main.async {
            self.state = .stopped
        }
        appendLog("[QEMU] VM stopped.")
    }

    private func sendQMPQuit() {
        guard !qmpSocketPath.isEmpty else { return }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        _ = qmpSocketPath.withCString { cstr in
            strncpy(&addr.sun_path.0, cstr, maxLen - 1)
        }

        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return }

        let cmds = "{\"execute\":\"qmp_capabilities\"}\n{\"execute\":\"quit\"}\n"
        _ = cmds.withCString { write(fd, $0, strlen($0)) }
    }
}
