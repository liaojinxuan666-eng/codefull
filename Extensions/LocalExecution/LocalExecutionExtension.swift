//
//  LocalExecutionExtension.swift
//  Code
//
//  Created by Ken Chung on 19/11/2022.
//  Upgraded to support native 64-bit Linux compilation & execution via QEMU aarch64
//  with automatic fallback to legacy ios_system execution.
//

import Foundation

private let EXTENSION_ID = "LOCAL_EXECUTION"

private let LEGACY_EXECUTION_COMMANDS = [
    "py": ["python3 -u {url}"],
    "js": ["node {url}"],
    "c": ["clang {url}", "wasm a.out"],
    "cpp": ["clang++ {url}", "wasm a.out"],
    "php": ["php {url}"],
    "java": [
        "javac {url}",
        "java -classpath \"{url_parent}\" \"{last_path_component_without_extension}\"",
    ],
]

private let LINUX_NATIVE_EXECUTION_COMMANDS: [String: String] = [
    "c": "clang -O2 -Wall \"/workspace/{rel_path}\" -o \"/tmp/{base_name}.out\" && \"/tmp/{base_name}.out\"",
    "cpp": "clang++ -std=c++20 -O2 -Wall \"/workspace/{rel_path}\" -o \"/tmp/{base_name}.out\" && \"/tmp/{base_name}.out\"",
    "py": "python3 -u \"/workspace/{rel_path}\"",
    "js": "node \"/workspace/{rel_path}\"",
    "ts": "npx tsx \"/workspace/{rel_path}\"",
    "go": "go run \"/workspace/{rel_path}\"",
    "rs": "rustc -O \"/workspace/{rel_path}\" -o \"/tmp/{base_name}.out\" && \"/tmp/{base_name}.out\"",
    "sh": "sh \"/workspace/{rel_path}\"",
    "php": "php \"/workspace/{rel_path}\"",
    "java": "javac \"/workspace/{rel_path}\" && java -cp \"/workspace/{rel_dir}\" \"{base_name}\"",
]

class LocalExecutionExtension: CodeAppExtension {
    override func onInitialize(app: MainApp, contribution: CodeAppExtension.Contribution) {
        let toolbarItem = ToolbarItem(
            extenionID: EXTENSION_ID,
            icon: "play",
            onClick: {
                Task {
                    await self.runCodeLocally(app: app)
                }
            },
            shortCut: .init("r", modifiers: [.command]),
            panelToFocusOnTap: "TERMINAL",
            shouldDisplay: { app in
                guard let activeTextEditor = app.activeTextEditor else { return false }
                guard activeTextEditor.url.isFileURL else { return false }
                let lang = activeTextEditor.languageIdentifier
                return LINUX_NATIVE_EXECUTION_COMMANDS[lang] != nil
                    || LEGACY_EXECUTION_COMMANDS[lang] != nil
            }
        )
        contribution.toolBar.registerItem(item: toolbarItem)
    }

    private func runCodeLocally(app: MainApp) async {
        guard let activeTextEditor = app.activeTextEditor else {
            return
        }

        await app.saveCurrentFile()

        let lang = activeTextEditor.languageIdentifier
        let qemuEngine = QEMULinuxEngine.shared

        // Prefer native 64-bit Linux compilation inside QEMU when running or configured
        if qemuEngine.state == .running || (qemuEngine.config.preferLinuxTerminal && qemuEngine.isFrameworkAvailable && qemuEngine.hasRequiredImages),
            let template = LINUX_NATIVE_EXECUTION_COMMANDS[lang],
            let workspaceRoot = app.workSpaceStorage.currentDirectory._url
        {
            let fileURL = activeTextEditor.url
            let relPath = fileURL.relativePath(from: workspaceRoot) ?? fileURL.lastPathComponent
            let relDir = (relPath as NSString).deletingLastPathComponent
            let baseName = fileURL.deletingPathExtension().lastPathComponent

            let cmd = template
                .replacingOccurrences(of: "{rel_path}", with: relPath)
                .replacingOccurrences(of: "{rel_dir}", with: relDir.isEmpty ? "." : relDir)
                .replacingOccurrences(of: "{base_name}", with: baseName)

            await MainActor.run {
                let provider = app.terminalManager.openQEMULinuxTerminal(
                    workspaceURL: workspaceRoot,
                    tabName: "Linux (QEMU)"
                )
                provider.sendCommand("cd /workspace && \(cmd)")
            }
            return
        }

        // Legacy ios_system fallback
        guard let activeTerminal = app.terminalManager.activeTerminal else {
            app.notificationManager.showErrorMessage("Cannot run: no active terminal.")
            return
        }

        guard let executor = await activeTerminal.executor else {
            app.notificationManager.showErrorMessage(
                "Cannot run: terminal '\(await activeTerminal.name)' has no executor.")
            return
        }

        guard executor.state == .idle else {
            app.notificationManager.showWarningMessage(
                "Cannot run: terminal '\(await activeTerminal.name)' executor is \(executor.state.displayName) (expected idle)."
            )
            return
        }

        guard let commands = LEGACY_EXECUTION_COMMANDS[lang] else {
            app.notificationManager.showWarningMessage(
                "Start the QEMU Linux VM in AI Agents sidebar to compile & run '\(lang)' natively.")
            return
        }

        let sanitizedUrl = activeTextEditor.url.path.replacingOccurrences(of: " ", with: #"\ "#)
        let urlParent = activeTextEditor.url.deletingLastPathComponent().path
        let lastPathComponentWithoutExtension = activeTextEditor.url.deletingPathExtension()
            .lastPathComponent
            .replacingOccurrences(of: " ", with: #"\ "#)
        let parsedCommands = commands.map {
            $0
                .replacingOccurrences(of: "{url}", with: sanitizedUrl)
                .replacingOccurrences(of: "{url_parent}", with: urlParent)
                .replacingOccurrences(
                    of: "{last_path_component_without_extension}",
                    with: lastPathComponentWithoutExtension)
        }

        if app.terminalOptions.value.shouldShowCompilerPath {
            await activeTerminal.executeScript(
                "localEcho.println(`\(parsedCommands.joined(separator: " && "))`);readLine('');")
        } else {
            let commandName =
                parsedCommands.first?.components(separatedBy: " ").first
                ?? activeTextEditor.languageIdentifier
            await activeTerminal.executeScript("localEcho.println(`\(commandName)`);readLine('');")
        }
        executor.evaluateCommands(parsedCommands)
    }
}
