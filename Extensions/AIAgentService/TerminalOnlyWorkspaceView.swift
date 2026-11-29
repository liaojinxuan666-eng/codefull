//
//  TerminalOnlyWorkspaceView.swift
//  Code
//
//  Full-screen Terminal-Only Mode (VS Code maximized terminal workflow):
//  Use this view to bootstrap Linux/Node 22/Claude Code/agy/Codex dependencies
//  with full screen real estate, then tap "IDE" to return to Explorer + Editor
//  sharing the exact same live terminal & QEMU session.
//

import SwiftUI

extension Notification.Name {
    static let toggleTerminalOnlyMode = Notification.Name("code.toggleTerminalOnlyMode")
    static let setTerminalOnlyMode = Notification.Name("code.setTerminalOnlyMode")
}

struct TerminalOnlyWorkspaceView: View {
    @EnvironmentObject var App: MainApp
    @ObservedObject private var engine = QEMULinuxEngine.shared
    @ObservedObject private var jit = JITDetector.shared

    let onExitToIDE: () -> Void

    @State private var showSetupDrawer: Bool = false

    private var workspaceURL: URL {
        App.workSpaceStorage.currentDirectory._url ?? getRootDirectory()
    }

    var body: some View {
        VStack(spacing: 0) {
            // Compact VS Code-style top bar for Terminal-Only Mode
            HStack(spacing: 10) {
                Button(action: onExitToIDE) {
                    HStack(spacing: 4) {
                        Image(systemName: "sidebar.left")
                        Text("返回 IDE")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.18))
                    .foregroundColor(.accentColor)
                    .cornerRadius(6)
                }

                Button(action: { withAnimation(.easeInOut(duration: 0.2)) { showSetupDrawer.toggle() } }) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(vmStatusColor)
                            .frame(width: 7, height: 7)
                        Text("Linux · \(jit.executionMode.shortBadge)")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                        Image(systemName: showSetupDrawer ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.14))
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Spacer()

                Menu {
                    Button {
                        launchQuickCommand("claude", tabName: "Claude Code")
                    } label: {
                        Label("Claude Code (claude)", systemImage: "sparkles")
                    }
                    Button {
                        launchQuickCommand("agy", tabName: "Antigravity CLI")
                    } label: {
                        Label("反重力 CLI (agy)", systemImage: "bolt.horizontal.circle")
                    }
                    Button {
                        launchQuickCommand("codex", tabName: "Codex CLI")
                    } label: {
                        Label("Codex CLI (codex)", systemImage: "terminal.fill")
                    }
                    Divider()
                    Button {
                        launchQuickCommand("sh /workspace/LinuxVM/linux-guest-init.sh", tabName: "Setup Node 22 & CLIs")
                    } label: {
                        Label("安装 Node 22 + 编译链 + AI CLI", systemImage: "arrow.down.circle")
                    }
                    Button {
                        App.terminalManager.createTerminal()
                    } label: {
                        Label("新建终端标签", systemImage: "plus")
                    }
                } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(6)
                }

                Button(action: {
                    if engine.state.isActive {
                        engine.stop()
                    } else {
                        engine.start(workspaceURL: workspaceURL)
                        _ = App.terminalManager.openQEMULinuxTerminal(
                            workspaceURL: workspaceURL,
                            tabName: "Linux (QEMU)"
                        )
                    }
                }) {
                    Image(systemName: engine.state.isActive ? "stop.circle.fill" : "play.circle.fill")
                        .font(.system(size: 17))
                        .foregroundColor(engine.state.isActive ? .red : .green)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(id: "titleBar.activeBackground"))

            if showSetupDrawer {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("沙盒目录: Documents/LinuxVM/")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(engine.hasRequiredImages ? "镜像就绪" : "需 Debian 镜像 + QEMU_EFI.fd")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(engine.hasRequiredImages ? .green : .orange)
                    }

                    if !engine.downloadStatus.isEmpty {
                        Text(engine.downloadStatus)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.accentColor)
                    }

                    HStack(spacing: 8) {
                        Button(action: {
                            Task { await engine.downloadDebianArm64Image() }
                        }) {
                            Label(
                                engine.isDownloadingImages ? "下载中..." : "一键下载 Debian 12 (arm64)",
                                systemImage: "icloud.and.arrow.down"
                            )
                            .font(.caption.bold())
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(engine.isDownloadingImages)

                        Button(action: {
                            engine.ensureVMStorageDirectoryPrepared()
                        }) {
                            Label("刷新 LinuxVM 目录", systemImage: "folder.badge.plus")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                    }

                    Text("提示：默认采用 Debian 12 (arm64 glibc) 镜像以原生兼容反重力 CLI (agy)、Claude Code (Node 22 LTS) 与 Codex CLI；在 /workspace 写的文件与 Code App 编辑器实时同步。")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding(10)
                .background(Color(id: "sideBar.background"))
                Divider()
            }

            // Full-screen live terminal shared with the main IDE
            MultiTerminalView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(id: "terminal.background"))
        .onAppear {
            engine.ensureVMStorageDirectoryPrepared()
        }
    }

    private var vmStatusColor: Color {
        switch engine.state {
        case .running: return jit.jitEnabled ? .green : .yellow
        case .starting: return .orange
        case .stopped: return .gray
        case .error: return .red
        }
    }

    private func launchQuickCommand(_ cmd: String, tabName: String) {
        engine.updateWorkspace(workspaceURL)
        let provider = App.terminalManager.openQEMULinuxTerminal(
            workspaceURL: workspaceURL,
            tabName: tabName,
            initialCommand: "cd /workspace && [ -f .code-agent-env.sh ] && . ./.code-agent-env.sh; \(cmd)"
        )
        _ = provider
    }
}
