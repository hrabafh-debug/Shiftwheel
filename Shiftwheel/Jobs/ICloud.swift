import Foundation

/// iCloud Drive items that are not downloaded yet must be fetched before they can be read.
enum ICloud {
    static func isNotDownloaded(_ url: URL) -> Bool {
        // A fresh URL: resource values of an existing one are cached and would never change while polling.
        let fresh = URL(fileURLWithPath: url.path(percentEncoded: false))
        guard let values = try? fresh.resourceValues(
            forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        ), values.isUbiquitousItem == true else { return false }
        let status = values.ubiquitousItemDownloadingStatus
        return status != .current && status != .downloaded
    }

    static func ensureAvailable(_ url: URL, timeout: Duration = .seconds(120)) async throws {
        guard isNotDownloaded(url) else { return }
        Log.jobs.info("Downloading iCloud item \(url.lastPathComponent, privacy: .private)")
        do {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
        } catch {
            Log.jobs.error("iCloud download failed to start: \(error.localizedDescription, privacy: .public)")
            throw JobError.iCloudNotDownloaded
        }
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            try await Task.sleep(for: .milliseconds(500))
            if !isNotDownloaded(url) { return }
        }
        throw JobError.iCloudNotDownloaded
    }
}
