//
//  QEMUTerminalServiceProvider.swift
//  Code
//
//  Bridges Code App's xterm.js TerminalInstance directly to the QEMU aarch64
//  Linux serial/PTY Unix domain socket via the existing TerminalServiceProvider protocol.
//

import Darwin
import Foundation

final class QEMUTerminalServiceProvider: TerminalServiceProvider {
    private let engine: QEMULinuxEngine
    private let ioQueue = DispatchQueue(label: "com.thebaselab.code.qemu.tty", qos: .userInitiated)
    private var socketFD: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var isConnected = false
    private var pendingCommands: [String] = []

    private var stdoutCallback: ((Data) -> Void)?
    private var stderrCallback: ((Data) -> Void)?
    private var disconnectCallback: (() -> Void)?

    init(engine: QEMULinuxEngine = .shared) {
        self.engine = engine
    }

    deinit {
        disconnect()
    }

    func connectToConsole(retries: Int = 25, delay: TimeInterval = 0.25) {
        ioQueue.async { [weak self] in
            self?.attemptConnect(remainingRetries: retries, delay: delay)
        }
    }

    private func attemptConnect(remainingRetries: Int, delay: TimeInterval) {
        guard !isConnected else { return }

        let sockPath = engine.consoleSocketPath
        if sockPath.isEmpty || !FileManager.default.fileExists(atPath: sockPath) {
            if remainingRetries > 0 && engine.state.isActive {
                ioQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.attemptConnect(remainingRetries: remainingRetries - 1, delay: delay)
                }
            } else {
                emitSetupBanner()
            }
            return
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            emitSetupBanner()
            return
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        _ = sockPath.withCString { cstr in
            strncpy(&addr.sun_path.0, cstr, maxLen - 1)
        }

        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        if result != 0 {
            close(fd)
            if remainingRetries > 0 && engine.state.isActive {
                ioQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.attemptConnect(remainingRetries: remainingRetries - 1, delay: delay)
                }
            } else {
                emitSetupBanner()
            }
            return
        }

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        self.socketFD = fd
        self.isConnected = true

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        source.setEventHandler { [weak self] in
            self?.readAvailableBytes()
        }
        source.setCancelHandler { [weak self] in
            if let fd = self?.socketFD, fd >= 0 {
                close(fd)
                self?.socketFD = -1
            }
        }
        self.readSource = source
        source.resume()

        let banner = "\r\n\u{001B}[32m[Code App QEMU Linux]\u{001B}[0m Connected (\(JITDetector.shared.executionMode.rawValue), Sandbox ON)\r\n"
        if let data = banner.data(using: .utf8) {
            DispatchQueue.main.async { self.stdoutCallback?(data) }
        }

        // Flush queued commands (e.g. AI CLI launch or native compile command)
        if !pendingCommands.isEmpty {
            let queued = pendingCommands
            pendingCommands.removeAll()
            for cmd in queued {
                sendRawString(cmd + "\n")
            }
        }
    }

    private func readAvailableBytes() {
        guard socketFD >= 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(socketFD, &buffer, buffer.count)
            if n > 0 {
                let data = Data(buffer[0..<n])
                DispatchQueue.main.async { [weak self] in
                    self?.stdoutCallback?(data)
                }
            } else if n == 0 {
                disconnect()
                break
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                }
                disconnect()
                break
            }
        }
    }

    private func emitSetupBanner() {
        let jit = JITDetector.shared
        let lines = [
            "",
            "\u{001B}[1;36m=== Code App · QEMU aarch64 Linux Runtime ===\u{001B}[0m",
            "Sandbox: \u{001B}[32mEnabled\u{001B}[0m | JIT: \(jit.jitEnabled ? "\u{001B}[32mActive (CS_DEBUGGED)\u{001B}[0m" : "\u{001B}[33mTCI Fallback (Attach StikDebug / TrollStore JIT)\u{001B}[0m")",
            "QEMU Framework: \(engine.isFrameworkAvailable ? "\u{001B}[32mEmbedded\u{001B}[0m" : "\u{001B}[31mMissing\u{001B}[0m (run Scripts/downloadQEMUFrameworks.sh)")",
            "Linux Images:   \(engine.hasRequiredImages ? "\u{001B}[32mReady\u{001B}[0m" : "\u{001B}[33mPlace debian-12-nocloud-arm64.qcow2 + QEMU_EFI.fd in Documents/LinuxVM/\u{001B}[0m")",
            "Open the \u{001B}[1mAI Agents\u{001B}[0m sidebar to start the VM or launch claude / agy / codex.",
            "",
        ]
        if let data = lines.joined(separator: "\r\n").data(using: .utf8) {
            DispatchQueue.main.async { [weak self] in
                self?.stdoutCallback?(data)
            }
        }
    }

    func sendCommand(_ command: String) {
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            if self.isConnected {
                self.sendRawString(command + "\n")
            } else {
                self.pendingCommands.append(command)
            }
        }
    }

    private func sendRawString(_ str: String) {
        guard let data = str.data(using: .utf8) else { return }
        writeInternal(data: data)
    }

    private func writeInternal(data: Data) {
        guard socketFD >= 0, isConnected else { return }
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var totalWritten = 0
            while totalWritten < data.count {
                let written = Darwin.write(socketFD, base.advanced(by: totalWritten), data.count - totalWritten)
                if written <= 0 {
                    if errno == EAGAIN || errno == EWOULDBLOCK {
                        usleep(1000)
                        continue
                    }
                    break
                }
                totalWritten += written
            }
        }
    }

    func disconnect() {
        ioQueue.async { [weak self] in
            guard let self = self else { return }
            let wasConnected = self.isConnected
            self.isConnected = false
            self.readSource?.cancel()
            self.readSource = nil
            if self.socketFD >= 0 {
                close(self.socketFD)
                self.socketFD = -1
            }
            if wasConnected {
                DispatchQueue.main.async {
                    self.disconnectCallback?()
                }
            }
        }
    }

    // MARK: - TerminalServiceProvider

    func kill() {
        // Send Ctrl-C (SIGINT) to foreground process in guest PTY
        write(data: Data([0x03]))
    }

    func setWindowsSize(cols: Int, rows: Int) {
        // Serial consoles do not carry out-of-band TIOCSWINSZ; silently sync via stty when idle if needed.
        // Kept non-intrusive so running TUIs (claude / agy / codex) are not polluted with keystrokes.
        _ = (cols, rows)
    }

    func write(data: Data) {
        ioQueue.async { [weak self] in
            self?.writeInternal(data: data)
        }
    }

    func onStdout(callback: @escaping (Data) -> Void) {
        self.stdoutCallback = callback
    }

    func onStderr(callback: @escaping (Data) -> Void) {
        self.stderrCallback = callback
    }

    func onDisconnect(callback: @escaping () -> Void) {
        self.disconnectCallback = callback
    }
}
