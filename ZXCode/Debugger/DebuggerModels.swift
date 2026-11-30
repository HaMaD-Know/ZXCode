import Foundation

public enum DebugSessionState: String, Sendable {
    case idle = "Idle"
    case running = "Running"
    case paused = "Paused at Breakpoint"
}

public struct DebugStackFrame: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let index: Int
    public let functionName: String
    public let fileName: String
    public let line: Int
}

public struct DebugVariable: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let name: String
    public let typeName: String
    public let value: String
}

public enum RuntimeLogLevel: String, Sendable {
    case stdout
    case stderr
    case system
}

public struct RuntimeLogEntry: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let timestamp = Date()
    public let level: RuntimeLogLevel
    public let message: String
}

public struct CrashReportSummary: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let fileName: String
    public let processName: String
    public let exceptionType: String
    public let terminationReason: String
    public let crashedThreadFrames: [String]
    public let rawPreview: String
}
