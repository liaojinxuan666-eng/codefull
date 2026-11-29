//
//  TerminalManager+QEMU.swift
//  Code
//
//  Extends TerminalManager with QEMU aarch64 Linux terminal lifecycle and command routing.
//

import Foundation

extension TerminalManager {
    /// Ensures the QEMU Linux VM is started for the given workspace and attaches a
    /// QEMUTerminalServiceProvider to the active terminal (or creates a new tab).
    @discardableResult
    func openQEMULinuxTerminal(
        workspaceURL: URL,
        tabName: String = "Linux (QEMU)",
        initialCommand: String? = nil,
        createNewTab: Bool = false
    ) -> QEMUTerminalServiceProvider {
        let engine = QEMULinuxEngine.shared
        if !engine.state.isActive {
            engine.start(workspaceURL: workspaceURL)
        }

        let targetTerminal: TerminalInstance
        if createNewTab, canCreateNewTerminal {
            targetTerminal = createTerminal(name: tabName)
        } else if let active = activeTerminal {
            targetTerminal = active
            renameTerminal(id: active.id, name: tabName)
        } else {
            targetTerminal = createTerminal(name: tabName)
        }

        if let existingProvider = targetTerminal.terminalServiceProvider as? QEMUTerminalServiceProvider {
            if let cmd = initialCommand, !cmd.isEmpty {
                existingProvider.sendCommand(cmd)
            }
            return existingProvider
        }

        let provider = QEMUTerminalServiceProvider(engine: engine)
        provider.onStdout { [weak targetTerminal] data in
            targetTerminal?.write(data: data)
        }
        provider.onStderr { [weak targetTerminal] data in
            targetTerminal?.write(data: data)
        }

        setActiveTerminal(id: targetTerminal.id)
        setTerminalServiceProviderForActiveTerminal(provider)
        provider.connectToConsole()

        if let cmd = initialCommand, !cmd.isEmpty {
            provider.sendCommand(cmd)
        }

        return provider
    }

    /// Returns the active QEMUTerminalServiceProvider if one is attached to any terminal.
    var activeQEMUProvider: QEMUTerminalServiceProvider? {
        if let active = activeTerminal?.terminalServiceProvider as? QEMUTerminalServiceProvider {
            return active
        }
        return terminals.compactMap { $0.terminalServiceProvider as? QEMUTerminalServiceProvider }.first
    }
}
