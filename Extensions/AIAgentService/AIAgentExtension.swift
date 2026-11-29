//
//  AIAgentExtension.swift
//  Code
//
//  Registers the AI Agents & QEMU Linux Runtime sidebar, Status Bar JIT/VM indicator,
//  and the Agent-controllable Browser bottom panel.
//

import SwiftUI

private let AI_AGENT_EXTENSION_ID = "AI_AGENT_RUNTIME"

enum AIAgentPreset: String, CaseIterable, Identifiable {
    case claude = "claude"
    case agy = "agy"
    case codex = "codex"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .agy: return "Antigravity CLI (agy)"
        case .codex: return "Codex CLI"
        }
    }

    var icon: String {
        switch self {
        case .claude: return "sparkles"
        case .agy: return "bolt.horizontal.circle"
        case .codex: return "terminal.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .claude: return "Anthropic agentic coding CLI"
        case .agy: return "Antigravity CLI (Linux arm64)"
        case .codex: return "OpenAI Codex CLI"
        }
    }
}

class AIAgentExtension: CodeAppExtension {
    override func onInitialize(app: MainApp, contribution: CodeAppExtension.Contribution) {
        QEMULinuxEngine.shared.ensureVMStorageDirectoryPrepared()
        if let url = app.workSpaceStorage.currentDirectory._url {
            QEMULinuxEngine.shared.updateWorkspace(url)
        }

        // Start local Agent Browser Bridge by default (localhost-only, 100% sandboxed)
        AgentBrowserBridge.shared.startBridge(port: QEMULinuxEngine.shared.config.browserBridgePort)

        // 1. Register Status Bar JIT / QEMU badge
        let statusItem = StatusBarItem(
            extensionID: AI_AGENT_EXTENSION_ID,
            view: AnyView(QEMUStatusBarBadge()),
            shouldDisplay: { _ in true },
            positionPreference: .left,
            positionPrecedence: 50
        )
        contribution.statusBar.registerItem(item: statusItem)

        // 2. Register Activity Bar sidebar for QEMU VM + AI CLIs
        var sidebarItem = ActivityBarItem(
            itemID: "AI_AGENTS",
            iconSystemName: "cpu",
            title: "AI Agents & Linux",
            shortcutKey: nil,
            modifiers: nil,
            view: AnyView(AIAgentSidebarView()),
            contextMenuItems: nil,
            bubble: {
                QEMULinuxEngine.shared.state == .running ? .text(JITDetector.shared.executionMode.shortBadge) : nil
            },
            isVisible: { true }
        )
        sidebarItem.positionPrecedence = 20
        contribution.activityBar.registerItem(item: sidebarItem)

        // 3. Register Agent Browser panel in bottom panel bar (next to TERMINAL)
        let browserPanel = Panel(
            labelId: "BROWSER",
            mainView: AnyView(AgentBrowserPanelView()),
            toolBarView: AnyView(EmptyView())
        )
        contribution.panel.registerPanel(panel: browserPanel)

        // 4. Register top-bar quick toggle for full-screen Terminal-Only Mode (works from Welcome & Editor screens)
        let terminalModeToolbar = ToolbarItem(
            extenionID: AI_AGENT_EXTENSION_ID,
            icon: "apple.terminal",
            onClick: {
                NotificationCenter.default.post(name: .toggleTerminalOnlyMode, object: nil)
            },
            shortCut: .init("j", modifiers: [.command, .shift]),
            panelToFocusOnTap: nil,
            shouldDisplay: { _ in true }
        )
        contribution.toolBar.registerItem(item: terminalModeToolbar)
    }

    override func onWorkSpaceStorageChanged(newUrl: URL) {
        QEMULinuxEngine.shared.updateWorkspace(newUrl)
    }
}

private struct QEMUStatusBarBadge: View {
    @ObservedObject private var engine = QEMULinuxEngine.shared
    @ObservedObject private var jit = JITDetector.shared

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
            Text("Linux · \(jit.executionMode.shortBadge)")
                .font(.system(size: 11, design: .monospaced))
        }
        .onTapGesture {
            _ = jit.refresh()
            NotificationCenter.default.post(name: .toggleTerminalOnlyMode, object: nil)
        }
    }

    private var statusColor: Color {
        switch engine.state {
        case .running: return jit.jitEnabled ? .green : .yellow
        case .starting: return .orange
        case .stopped: return .gray
        case .error: return .red
        }
    }
}

private struct AIAgentSidebarView: View {
    @EnvironmentObject var App: MainApp
    @ObservedObject private var engine = QEMULinuxEngine.shared
    @ObservedObject private var jit = JITDetector.shared
    @ObservedObject private var browserBridge = AgentBrowserBridge.shared

    @SceneStorage("panel.visible") private var showsPanel: Bool = DefaultUIState.PANEL_IS_VISIBLE
    @SceneStorage("panel.focusedId") private var currentPanel: String = DefaultUIState.PANEL_FOCUSED_ID

    @AppStorage("agent.env.anthropicKey") private var anthropicKey: String = ""
    @AppStorage("agent.env.openaiKey") private var openaiKey: String = ""
    @AppStorage("agent.env.httpProxy") private var httpProxy: String = ""
    @AppStorage("agent.cmd.claude") private var claudeCmd: String = "claude"
    @AppStorage("agent.cmd.agy") private var agyCmd: String = "agy"
    @AppStorage("agent.cmd.codex") private var codexCmd: String = "codex"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("LINUX RUNTIME & AI AGENTS")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)

                // Runtime & JIT Status Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(engine.state.label, systemImage: "server.rack")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(jit.jitEnabled ? "TCG JIT" : "TCI Mode")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(jit.jitEnabled ? Color.green.opacity(0.2) : Color.orange.opacity(0.2))
                            .foregroundColor(jit.jitEnabled ? .green : .orange)
                            .cornerRadius(4)
                    }

                    Text("App Sandbox: Active · RAM \(engine.config.memoryMB)MB · \(engine.config.cpuCores) vCPU")
                        .font(.caption2)
                        .foregroundColor(.secondary)

                    if !jit.jitEnabled {
                        Text("Attach StikDebug or launch via TrollStore JIT to unlock full TCG JIT speed.")
                            .font(.caption2)
                            .foregroundColor(.orange)
                    }

                    HStack(spacing: 8) {
                        Button(action: { toggleVM() }) {
                            Label(engine.state.isActive ? "Stop VM" : "Start VM",
                                  systemImage: engine.state.isActive ? "stop.fill" : "play.fill")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(engine.state.isActive ? .red : .accentColor)

                        Button(action: { _ = jit.refresh() }) {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .help("Re-check CS_DEBUGGED JIT status")
                    }

                    Button(action: { openLinuxShell() }) {
                        Label("Open Linux Terminal (/workspace)", systemImage: "apple.terminal")
                            .font(.caption)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button(action: {
                        NotificationCenter.default.post(name: .setTerminalOnlyMode, object: true)
                    }) {
                        Label("全屏纯终端模式 (装依赖 / Agent)", systemImage: "rectangle.inset.filled")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08))
                .cornerRadius(8)

                // One-Tap AI CLI Launchers
                VStack(alignment: .leading, spacing: 8) {
                    Text("AI CODING AGENTS")
                        .font(.caption.bold())
                        .foregroundColor(.secondary)

                    ForEach(AIAgentPreset.allCases) { preset in
                        Button(action: { launchAgent(preset) }) {
                            HStack(spacing: 10) {
                                Image(systemName: preset.icon)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.displayName)
                                        .font(.subheadline.weight(.medium))
                                    Text(preset.subtitle)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "play.circle")
                                    .foregroundColor(.accentColor)
                            }
                            .padding(8)
                            .background(Color.secondary.opacity(0.08))
                            .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Agent Browser Bridge Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("AGENT BROWSER BRIDGE")
                            .font(.caption.bold())
                            .foregroundColor(.secondary)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { browserBridge.isBridgeRunning },
                            set: { enabled in
                                if enabled {
                                    browserBridge.startBridge(port: engine.config.browserBridgePort)
                                } else {
                                    browserBridge.stopBridge()
                                }
                            }
                        ))
                        .labelsHidden()
                    }

                    Text("Guest URL: http://10.0.2.2:\(browserBridge.bridgePort)\nEndpoints: /navigate, /dom, /eval, /console, /click, /type, /screenshot")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)

                    Button(action: {
                        showsPanel = true
                        currentPanel = "BROWSER"
                    }) {
                        Label("Focus Live Browser Panel", systemImage: "safari")
                            .font(.caption)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08))
                .cornerRadius(8)

                // Environment & CLI Config
                DisclosureGroup("Environment & VM Settings") {
                    VStack(alignment: .leading, spacing: 8) {
                        SecureField("ANTHROPIC_API_KEY", text: $anthropicKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                        SecureField("OPENAI_API_KEY", text: $openaiKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                        TextField("HTTP_PROXY (optional)", text: $httpProxy)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .autocapitalization(.none)

                        Stepper("RAM: \(engine.config.memoryMB) MB",
                                value: $engine.config.memoryMB,
                                in: 512...4096,
                                step: 256)
                            .font(.caption)
                        Stepper("vCPU Cores: \(engine.config.cpuCores)",
                                value: $engine.config.cpuCores,
                                in: 1...max(1, jit.availableCores))
                            .font(.caption)

                        Toggle("Prefer QEMU for Run (Cmd+R)", isOn: $engine.config.preferLinuxTerminal)
                            .font(.caption)
                    }
                    .padding(.top, 6)
                }
                .font(.caption.bold())
            }
            .padding(12)
        }
    }

    private var workspaceURL: URL {
        App.workSpaceStorage.currentDirectory._url ?? getRootDirectory()
    }

    private func currentEnvDict() -> [String: String] {
        var env: [String: String] = [:]
        if !anthropicKey.isEmpty { env["ANTHROPIC_API_KEY"] = anthropicKey }
        if !openaiKey.isEmpty { env["OPENAI_API_KEY"] = openaiKey }
        if !httpProxy.isEmpty {
            env["HTTP_PROXY"] = httpProxy
            env["HTTPS_PROXY"] = httpProxy
        }
        return env
    }

    private func toggleVM() {
        if engine.state.isActive {
            engine.stop()
        } else {
            engine.updateWorkspace(workspaceURL)
            engine.syncAgentEnvFile(envVars: currentEnvDict())
            engine.start(workspaceURL: workspaceURL)
        }
    }

    private func openLinuxShell() {
        engine.updateWorkspace(workspaceURL)
        engine.syncAgentEnvFile(envVars: currentEnvDict())
        showsPanel = true
        currentPanel = "TERMINAL"
        _ = App.terminalManager.openQEMULinuxTerminal(
            workspaceURL: workspaceURL,
            tabName: "Linux (QEMU)",
            initialCommand: "cd /workspace && [ -f .code-agent-env.sh ] && . ./.code-agent-env.sh"
        )
    }

    private func launchAgent(_ preset: AIAgentPreset) {
        engine.updateWorkspace(workspaceURL)
        engine.syncAgentEnvFile(envVars: currentEnvDict())
        let binary: String
        switch preset {
        case .claude: binary = claudeCmd
        case .agy: binary = agyCmd
        case .codex: binary = codexCmd
        }
        let launchCmd = "cd /workspace && [ -f .code-agent-env.sh ] && . ./.code-agent-env.sh; \(binary)"
        showsPanel = true
        currentPanel = "TERMINAL"
        _ = App.terminalManager.openQEMULinuxTerminal(
            workspaceURL: workspaceURL,
            tabName: preset.displayName,
            initialCommand: launchCmd,
            createNewTab: false
        )
    }
}
