import Foundation

/// Diagnostic logger for capturing application events and errors
@MainActor
final class DiagnosticLogger: DiagnosticLoggerProtocol {
    
    // MARK: - Types
    
    /// A single log entry with timestamp, level, category, message, and optional metadata
    struct LogEntry: Sendable, Encodable {
        let timestamp: Date
        let level: String
        let category: String
        let message: String
        let metadata: [String: String]?
    }
    
    // MARK: - Properties
    
    private(set) var isEnabled: Bool = false
    private(set) var isDebugMode: Bool = false
    
    private var entries: ArraySlice<LogEntry> = []
    private let maxEntries = 5000
    private let entryLifetime: TimeInterval = 24 * 60 * 60 // 24 hours
    
    var entryCount: Int {
        entries.count
    }
    
    var recentEntryCount: Int {
        let cutoff = Date().addingTimeInterval(-entryLifetime)
        return entries.count { $0.timestamp >= cutoff }
    }
    
    // MARK: - Initialization
    
    init() {}
    
    // MARK: - Public Methods
    
    func log(level: String, category: String, message: String, metadata: [String: String]? = nil) {
        guard isEnabled else { return }
        
        // Level filtering
        if !isDebugMode {
            // Only capture warning and error in normal mode
            guard level == "warning" || level == "error" else { return }
        }
        
        let now = Date()
        let cutoff = now.addingTimeInterval(-entryLifetime)
        while let oldest = entries.first, oldest.timestamp < cutoff || entries.count >= maxEntries {
            entries.removeFirst()
        }
        // A slice drops the head without moving every entry. Periodically release its backing storage.
        if entries.startIndex >= maxEntries {
            entries = ArraySlice(Array(entries))
        }

        let entry = LogEntry(
            timestamp: now,
            level: level,
            category: category,
            message: message,
            metadata: metadata
        )
        
        entries.append(entry)
    }
    
    func exportJSON() throws -> Data {
        let cutoff = Date().addingTimeInterval(-entryLifetime)
        let recentEntries = entries.filter { $0.timestamp >= cutoff }
        
        struct Export: Encodable {
            let export_time = Date()
            let app_version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
            let system_version = ProcessInfo.processInfo.operatingSystemVersionString
            let entry_count: Int
            let entries: [LogEntry]
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        return try encoder.encode(Export(entry_count: recentEntries.count, entries: recentEntries))
    }
    
    func exportPlainText() -> String {
        let cutoff = Date().addingTimeInterval(-entryLifetime)
        let recentEntries = entries.filter { $0.timestamp >= cutoff }
        
        var output = """
        LGTVMenuBar Diagnostic Log
        Export Time: \(formatDate(Date()))
        App Version: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown")
        System Version: \(ProcessInfo.processInfo.operatingSystemVersionString)
        Entry Count: \(recentEntries.count)
        
        ================================================================================
        
        """
        
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        
        for entry in recentEntries {
            let timestamp = dateFormatter.string(from: entry.timestamp)
            let levelPadded = entry.level.uppercased().padding(toLength: 7, withPad: " ", startingAt: 0)
            output += "[\(timestamp)] [\(levelPadded)] [\(entry.category)]\n"
            output += "  \(entry.message)\n"
            
            if let metadata = entry.metadata, !metadata.isEmpty {
                output += "  Metadata:\n"
                for (key, value) in metadata.sorted(by: { $0.key < $1.key }) {
                    output += "    \(key): \(value)\n"
                }
            }
            output += "\n"
        }
        
        return output
    }
    
    func clear() {
        entries.removeAll()
    }
    
    func enable() {
        isEnabled = true
    }
    
    func disable() {
        isEnabled = false
    }
    
    func setDebugMode(_ enabled: Bool) {
        isDebugMode = enabled
    }
    
    // MARK: - Private Methods
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter.string(from: date)
    }
}
