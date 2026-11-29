//
//  AgentBrowserBridge.swift
//  Code
//
//  Local HTTP/JSON bridge (127.0.0.1:19222, reachable from QEMU guest at 10.0.2.2:19222)
//  giving Claude Code, Antigravity CLI (agy), and Codex CLI full control over Code App's
//  built-in WKWebView: navigate, eval JS, DOM snapshot, console logs, click/type, and screenshots.
//

import Combine
import Foundation
import GCDWebServers
import UIKit
import WebKit

struct BrowserConsoleEntry: Identifiable, Codable {
    let id: UUID
    let timestamp: TimeInterval
    let level: String
    let message: String
}

final class AgentBrowserBridge: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler {
    static let shared = AgentBrowserBridge()

    @Published var currentURLString: String = "http://127.0.0.1:3000"
    @Published var pageTitle: String = "Agent Browser"
    @Published var isLoading: Bool = false
    @Published var isBridgeRunning: Bool = false
    @Published var bridgePort: Int = 19222
    @Published private(set) var consoleLogs: [BrowserConsoleEntry] = []

    let webView: WKWebView
    private let server = GCDWebServer()
    private var navigationWaiters: [(Bool) -> Void] = []

    private override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let controller = WKUserContentController()
        let consoleHookJS = """
            (function() {
                if (window.__codeAgentConsoleHooked) return;
                window.__codeAgentConsoleHooked = true;
                function send(level, args) {
                    try {
                        var text = Array.prototype.slice.call(args).map(function(a) {
                            if (typeof a === 'object') {
                                try { return JSON.stringify(a); } catch (e) { return String(a); }
                            }
                            return String(a);
                        }).join(' ');
                        window.webkit.messageHandlers.codeAgentConsole.postMessage({
                            level: level,
                            message: text
                        });
                    } catch (e) {}
                }
                ['log', 'warn', 'error', 'info'].forEach(function(fn) {
                    var orig = console[fn];
                    console[fn] = function() {
                        send(fn, arguments);
                        if (orig) orig.apply(console, arguments);
                    };
                });
                window.addEventListener('error', function(e) {
                    send('uncaught', [e.message + ' (' + e.filename + ':' + e.lineno + ')']);
                });
                window.addEventListener('unhandledrejection', function(e) {
                    send('rejection', [String(e.reason)]);
                });
            })();
            """
        let script = WKUserScript(source: consoleHookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        controller.addUserScript(script)
        config.userContentController = controller

        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init()

        self.webView.navigationDelegate = self
        self.webView.allowsBackForwardNavigationGestures = true
        controller.add(self, name: "codeAgentConsole")
    }

    // MARK: - Bridge Server Lifecycle

    func startBridge(port: Int = 19222) {
        guard !server.isRunning else { return }
        self.bridgePort = port
        server.removeAllHandlers()
        registerHandlers()

        do {
            try server.start(options: [
                GCDWebServerOption_Port: UInt(port),
                GCDWebServerOption_BindToLocalhost: true,
                GCDWebServerOption_AutomaticallySuspendInBackground: false,
            ])
            DispatchQueue.main.async {
                self.isBridgeRunning = true
            }
        } catch {
            DispatchQueue.main.async {
                self.isBridgeRunning = false
            }
        }
    }

    func stopBridge() {
        if server.isRunning {
            server.stop()
            server.removeAllHandlers()
        }
        DispatchQueue.main.async {
            self.isBridgeRunning = false
        }
    }

    // MARK: - Navigation Helpers

    func navigate(to urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let url = URL(string: normalized) else { return }
        DispatchQueue.main.async {
            self.currentURLString = url.absoluteString
            self.webView.load(URLRequest(url: url))
        }
    }

    func clearConsole() {
        DispatchQueue.main.async {
            self.consoleLogs.removeAll()
        }
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "codeAgentConsole",
            let body = message.body as? [String: Any],
            let level = body["level"] as? String,
            let text = body["message"] as? String
        else { return }

        let entry = BrowserConsoleEntry(
            id: UUID(),
            timestamp: Date().timeIntervalSince1970,
            level: level,
            message: text
        )
        DispatchQueue.main.async {
            self.consoleLogs.append(entry)
            if self.consoleLogs.count > 200 {
                self.consoleLogs.removeFirst(self.consoleLogs.count - 200)
            }
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        DispatchQueue.main.async {
            self.isLoading = true
            if let url = webView.url?.absoluteString {
                self.currentURLString = url
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.async {
            self.isLoading = false
            self.currentURLString = webView.url?.absoluteString ?? self.currentURLString
            self.pageTitle = webView.title ?? "Agent Browser"
            let waiters = self.navigationWaiters
            self.navigationWaiters.removeAll()
            waiters.forEach { $0(true) }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishNavigationWithError()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishNavigationWithError()
    }

    private func finishNavigationWithError() {
        DispatchQueue.main.async {
            self.isLoading = false
            let waiters = self.navigationWaiters
            self.navigationWaiters.removeAll()
            waiters.forEach { $0(false) }
        }
    }

    // MARK: - HTTP API for AI Agents

    private func jsonResponse(_ obj: Any, statusCode: Int = 200) -> GCDWebServerDataResponse {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted])) ?? Data("{}".utf8)
        let resp = GCDWebServerDataResponse(data: data, contentType: "application/json; charset=utf-8")
        resp.statusCode = statusCode
        return resp
    }

    private func parseJSONBody(_ request: GCDWebServerRequest) -> [String: Any]? {
        guard let dataReq = request as? GCDWebServerDataRequest,
            let obj = try? JSONSerialization.jsonObject(with: dataReq.data) as? [String: Any]
        else { return nil }
        return obj
    }

    private func evalSync(js: String, timeout: TimeInterval = 10.0) -> (Any?, String?) {
        let sem = DispatchSemaphore(value: 0)
        var outVal: Any?
        var outErr: String?
        DispatchQueue.main.async {
            self.webView.evaluateJavaScript(js) { val, err in
                outVal = val
                outErr = err?.localizedDescription
                sem.signal()
            }
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            return (nil, "JS evaluation timed out")
        }
        return (outVal, outErr)
    }

    private func registerHandlers() {
        // 1. Health & current state
        server.addHandler(forMethod: "GET", path: "/health", request: GCDWebServerRequest.self) { [weak self] _ in
            guard let self = self else { return GCDWebServerDataResponse(statusCode: 500) }
            return self.jsonResponse([
                "ok": true,
                "url": self.currentURLString,
                "title": self.pageTitle,
                "isLoading": self.isLoading,
                "consoleCount": self.consoleLogs.count,
            ])
        }

        // 2. Navigate
        server.addHandler(forMethod: "POST", path: "/navigate", request: GCDWebServerDataRequest.self) { [weak self] req in
            guard let self = self,
                let body = self.parseJSONBody(req),
                let urlStr = body["url"] as? String
            else {
                return self?.jsonResponse(["ok": false, "error": "Missing 'url' field"], statusCode: 400)
                    ?? GCDWebServerDataResponse(statusCode: 400)
            }

            let sem = DispatchSemaphore(value: 0)
            var loaded = false
            DispatchQueue.main.async {
                self.navigationWaiters.append { ok in
                    loaded = ok
                    sem.signal()
                }
                self.navigate(to: urlStr)
            }
            _ = sem.wait(timeout: .now() + 15.0)
            return self.jsonResponse([
                "ok": loaded,
                "url": self.currentURLString,
                "title": self.pageTitle,
            ])
        }

        // 3. Evaluate JS
        server.addHandler(forMethod: "POST", path: "/eval", request: GCDWebServerDataRequest.self) { [weak self] req in
            guard let self = self,
                let body = self.parseJSONBody(req),
                let js = body["js"] as? String
            else {
                return self?.jsonResponse(["ok": false, "error": "Missing 'js' field"], statusCode: 400)
                    ?? GCDWebServerDataResponse(statusCode: 400)
            }
            let (val, err) = self.evalSync(js: js)
            if let err = err {
                return self.jsonResponse(["ok": false, "error": err], statusCode: 500)
            }
            let safeVal: Any = (val != nil && JSONSerialization.isValidJSONObject(["v": val!])) ? val! : String(describing: val ?? "null")
            return self.jsonResponse(["ok": true, "result": safeVal])
        }

        // 4. Structured DOM & interactive elements snapshot
        server.addHandler(forMethod: "GET", path: "/dom", request: GCDWebServerRequest.self) { [weak self] _ in
            guard let self = self else { return GCDWebServerDataResponse(statusCode: 500) }
            let domJS = """
                (function() {
                    var interactive = Array.from(document.querySelectorAll('a,button,input,textarea,select,[role="button"]'))
                        .slice(0, 80)
                        .map(function(el, idx) {
                            var r = el.getBoundingClientRect();
                            var sel = el.id ? ('#' + el.id) :
                                (el.getAttribute('name') ? (el.tagName.toLowerCase() + '[name="' + el.getAttribute('name') + '"]') :
                                (el.tagName.toLowerCase() + ':nth-of-type(' + (idx + 1) + ')'));
                            return {
                                tag: el.tagName.toLowerCase(),
                                selector: sel,
                                text: (el.innerText || el.value || el.placeholder || '').trim().slice(0, 120),
                                href: el.href || null,
                                visible: r.width > 0 && r.height > 0
                            };
                        });
                    return JSON.stringify({
                        url: location.href,
                        title: document.title,
                        text: (document.body ? document.body.innerText : '').slice(0, 8000),
                        elements: interactive
                    });
                })();
                """
            let (val, err) = self.evalSync(js: domJS)
            if let err = err {
                return self.jsonResponse(["ok": false, "error": err], statusCode: 500)
            }
            if let jsonStr = val as? String, let data = jsonStr.data(using: .utf8) {
                return GCDWebServerDataResponse(data: data, contentType: "application/json; charset=utf-8")
            }
            return self.jsonResponse(["ok": true, "raw": String(describing: val ?? "")])
        }

        // 5. Console logs
        server.addHandler(forMethod: "GET", path: "/console", request: GCDWebServerRequest.self) { [weak self] req in
            guard let self = self else { return GCDWebServerDataResponse(statusCode: 500) }
            let shouldClear = (req.query?["clear"] == "1")
            let entries = self.consoleLogs.map {
                ["timestamp": $0.timestamp, "level": $0.level, "message": $0.message] as [String: Any]
            }
            if shouldClear { self.clearConsole() }
            return self.jsonResponse(["ok": true, "logs": entries])
        }

        // 6. Click CSS selector
        server.addHandler(forMethod: "POST", path: "/click", request: GCDWebServerDataRequest.self) { [weak self] req in
            guard let self = self,
                let body = self.parseJSONBody(req),
                let selector = body["selector"] as? String
            else {
                return self?.jsonResponse(["ok": false, "error": "Missing 'selector'"], statusCode: 400)
                    ?? GCDWebServerDataResponse(statusCode: 400)
            }
            let escaped = selector.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            let js = """
                (function() {
                    var el = document.querySelector('\(escaped)');
                    if (!el) return 'NOT_FOUND';
                    el.scrollIntoView({block: 'center'});
                    el.click();
                    return 'CLICKED';
                })();
                """
            let (val, err) = self.evalSync(js: js)
            if let err = err { return self.jsonResponse(["ok": false, "error": err], statusCode: 500) }
            let ok = (val as? String) == "CLICKED"
            return self.jsonResponse(["ok": ok, "status": val ?? "unknown"], statusCode: ok ? 200 : 404)
        }

        // 7. Type into input / textarea (React/Vue compatible)
        server.addHandler(forMethod: "POST", path: "/type", request: GCDWebServerDataRequest.self) { [weak self] req in
            guard let self = self,
                let body = self.parseJSONBody(req),
                let selector = body["selector"] as? String,
                let text = body["text"] as? String
            else {
                return self?.jsonResponse(["ok": false, "error": "Missing 'selector' or 'text'"], statusCode: 400)
                    ?? GCDWebServerDataResponse(statusCode: 400)
            }
            let escSel = selector.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            let escTxt = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'").replacingOccurrences(of: "\n", with: "\\n")
            let js = """
                (function() {
                    var el = document.querySelector('\(escSel)');
                    if (!el) return 'NOT_FOUND';
                    el.focus();
                    var proto = Object.getPrototypeOf(el);
                    var desc = Object.getOwnPropertyDescriptor(proto, 'value');
                    if (desc && desc.set) { desc.set.call(el, '\(escTxt)'); } else { el.value = '\(escTxt)'; }
                    el.dispatchEvent(new Event('input', { bubbles: true }));
                    el.dispatchEvent(new Event('change', { bubbles: true }));
                    return 'TYPED';
                })();
                """
            let (val, err) = self.evalSync(js: js)
            if let err = err { return self.jsonResponse(["ok": false, "error": err], statusCode: 500) }
            let ok = (val as? String) == "TYPED"
            return self.jsonResponse(["ok": ok, "status": val ?? "unknown"], statusCode: ok ? 200 : 404)
        }

        // 8. Live WKWebView Screenshot (also saved to /workspace/.code-browser/latest.png)
        server.addHandler(forMethod: "GET", path: "/screenshot", request: GCDWebServerRequest.self) { [weak self] req in
            guard let self = self else { return GCDWebServerDataResponse(statusCode: 500) }
            let sem = DispatchSemaphore(value: 0)
            var pngData: Data?
            DispatchQueue.main.async {
                let cfg = WKSnapshotConfiguration()
                self.webView.takeSnapshot(with: cfg) { image, _ in
                    pngData = image?.pngData()
                    sem.signal()
                }
            }
            _ = sem.wait(timeout: .now() + 10.0)
            guard let png = pngData else {
                return self.jsonResponse(["ok": false, "error": "Snapshot failed (ensure BROWSER panel is visible)"], statusCode: 500)
            }

            // Persist into shared workspace so Linux agents can open /workspace/.code-browser/latest.png
            var guestPath = ""
            if let ws = QEMULinuxEngine.shared.activeWorkspaceURL, ws.isFileURL {
                let dir = ws.appendingPathComponent(".code-browser", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let fileURL = dir.appendingPathComponent("latest.png")
                try? png.write(to: fileURL)
                guestPath = "/workspace/.code-browser/latest.png"
            }

            if req.query?["format"] == "png" {
                return GCDWebServerDataResponse(data: png, contentType: "image/png")
            }

            return self.jsonResponse([
                "ok": true,
                "path": guestPath,
                "bytes": png.count,
                "base64": png.base64EncodedString(),
            ])
        }
    }
}
