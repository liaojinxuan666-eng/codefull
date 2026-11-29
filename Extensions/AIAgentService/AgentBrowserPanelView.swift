//
//  AgentBrowserPanelView.swift
//  Code
//
//  Interactive WKWebView browser panel shared between the user and AI CLI agents
//  (Claude Code, Antigravity CLI, Codex) running inside the QEMU Linux VM.
//

import SwiftUI
import WebKit

private struct AgentBrowserWebViewRepresentable: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct AgentBrowserPanelView: View {
    @ObservedObject private var bridge = AgentBrowserBridge.shared
    @State private var urlInput: String = "http://127.0.0.1:3000"
    @State private var showConsole: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: { bridge.webView.goBack() }) {
                    Image(systemName: "chevron.left")
                }
                .disabled(!bridge.webView.canGoBack)

                Button(action: { bridge.webView.goForward() }) {
                    Image(systemName: "chevron.right")
                }
                .disabled(!bridge.webView.canGoForward)

                Button(action: { bridge.webView.reload() }) {
                    Image(systemName: bridge.isLoading ? "xmark" : "arrow.clockwise")
                }

                TextField("http://127.0.0.1:3000", text: $urlInput, onCommit: {
                    bridge.navigate(to: urlInput)
                })
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .autocapitalization(.none)
                .disableAutocorrection(true)

                Button(action: { showConsole.toggle() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "terminal")
                        if !bridge.consoleLogs.isEmpty {
                            Text("\(bridge.consoleLogs.count)")
                                .font(.caption2)
                        }
                    }
                }
                .help("Toggle Browser Console")

                Button(action: {
                    if bridge.isBridgeRunning {
                        bridge.stopBridge()
                    } else {
                        bridge.startBridge(port: QEMULinuxEngine.shared.config.browserBridgePort)
                    }
                }) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(bridge.isBridgeRunning ? Color.green : Color.gray)
                            .frame(width: 7, height: 7)
                        Text(bridge.isBridgeRunning ? ":\(bridge.bridgePort)" : "Bridge Off")
                            .font(.system(size: 11, design: .monospaced))
                    }
                }
                .help("Toggle AI Agent Browser Bridge")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color(id: "panel.background"))

            Divider()

            AgentBrowserWebViewRepresentable(webView: bridge.webView)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showConsole {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Browser Console (visible to Agents at /console)")
                            .font(.caption.bold())
                        Spacer()
                        Button("Clear") { bridge.clearConsole() }
                            .font(.caption)
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 4)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(bridge.consoleLogs) { log in
                                HStack(alignment: .top, spacing: 6) {
                                    Text("[\(log.level)]")
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundColor(colorForLevel(log.level))
                                    Text(log.message)
                                        .font(.system(size: 11, design: .monospaced))
                                        .textSelection(.enabled)
                                }
                                .padding(.horizontal, 8)
                            }
                        }
                    }
                    .frame(height: 120)
                }
                .background(Color(id: "terminal.background"))
            }
        }
        .onReceive(bridge.$currentURLString) { newURL in
            if !newURL.isEmpty {
                urlInput = newURL
            }
        }
    }

    private func colorForLevel(_ level: String) -> Color {
        switch level {
        case "error", "uncaught", "rejection": return .red
        case "warn": return .yellow
        default: return .secondary
        }
    }
}
