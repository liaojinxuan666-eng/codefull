//
//  JITDetector.swift
//  Code
//
//  Detects iOS JIT availability (CS_DEBUGGED via StikDebug / TrollStore / SideStore / Xcode)
//  while strictly preserving the standard iOS App Sandbox.
//

import Combine
import Darwin
import Foundation

@_silgen_name("csops")
private func darwin_csops(
    _ pid: pid_t,
    _ ops: UInt32,
    _ useraddr: UnsafeMutableRawPointer?,
    _ usersize: Int
) -> Int32

private let CS_OPS_STATUS: UInt32 = 0
private let CS_DEBUGGED: UInt32 = 0x1000_0000
private let CS_DYNAMIC_VALID: UInt32 = 0x0000_0001

enum QEMUExecutionMode: String, Codable {
    case tcgJIT = "TCG JIT"
    case tciInterpreter = "TCI Interpreter"

    var shortBadge: String {
        switch self {
        case .tcgJIT: return "JIT"
        case .tciInterpreter: return "TCI"
        }
    }

    var description: String {
        switch self {
        case .tcgJIT:
            return "CS_DEBUGGED active — QEMU TCG JIT enabled for near-native aarch64 speed."
        case .tciInterpreter:
            return "Sandbox mode without JIT — falling back to QEMU TCI interpreter. Attach StikDebug or launch with TrollStore JIT for full speed."
        }
    }
}

final class JITDetector: ObservableObject {
    static let shared = JITDetector()

    @Published private(set) var jitEnabled: Bool = false
    @Published private(set) var csFlags: UInt32 = 0
    @Published private(set) var executionMode: QEMUExecutionMode = .tciInterpreter

    let physicalMemoryMB: Int
    let availableCores: Int
    let recommendedMemoryMB: Int
    let recommendedCores: Int

    private var pollTimer: Timer?

    private init() {
        let totalBytes = ProcessInfo.processInfo.physicalMemory
        let totalMB = Int(totalBytes / (1024 * 1024))
        self.physicalMemoryMB = totalMB
        self.availableCores = max(1, ProcessInfo.processInfo.activeProcessorCount)

        // Conservative memory ceiling for iOS App Sandbox with increased-memory-limit entitlement
        if totalMB >= 7500 {
            self.recommendedMemoryMB = 2048
        } else if totalMB >= 5500 {
            self.recommendedMemoryMB = 1536
        } else if totalMB >= 3500 {
            self.recommendedMemoryMB = 1024
        } else {
            self.recommendedMemoryMB = 768
        }

        self.recommendedCores = min(4, max(2, self.availableCores / 2))
        refresh()
    }

    @discardableResult
    func refresh() -> Bool {
        var flags: UInt32 = 0
        let result = darwin_csops(getpid(), CS_OPS_STATUS, &flags, MemoryLayout<UInt32>.size)
        let isDebugged = (result == 0) && ((flags & CS_DEBUGGED) != 0)

        let update = {
            self.csFlags = flags
            self.jitEnabled = isDebugged
            self.executionMode = isDebugged ? .tcgJIT : .tciInterpreter
        }

        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.async(execute: update)
        }
        return isDebugged
    }

    /// Polls periodically so attaching StikDebug after app launch is picked up automatically.
    func startMonitoring(interval: TimeInterval = 3.0) {
        stopMonitoring()
        DispatchQueue.main.async {
            self.pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) {
                [weak self] _ in
                self?.refresh()
            }
        }
    }

    func stopMonitoring() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
}
