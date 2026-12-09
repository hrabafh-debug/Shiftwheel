import os

enum Log {
    private static let subsystem = "app.shiftwheel"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let permissions = Logger(subsystem: subsystem, category: "permissions")
    static let tools = Logger(subsystem: subsystem, category: "tools")
}
