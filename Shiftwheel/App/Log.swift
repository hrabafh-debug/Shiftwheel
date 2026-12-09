import os

enum Log {
    private static let subsystem = "app.shiftwheel"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let permissions = Logger(subsystem: subsystem, category: "permissions")
    static let tools = Logger(subsystem: subsystem, category: "tools")
    static let drag = Logger(subsystem: subsystem, category: "drag")
    static let keys = Logger(subsystem: subsystem, category: "keys")
    static let wheel = Logger(subsystem: subsystem, category: "wheel")
    static let jobs = Logger(subsystem: subsystem, category: "jobs")
    static let engine = Logger(subsystem: subsystem, category: "engine")
}
