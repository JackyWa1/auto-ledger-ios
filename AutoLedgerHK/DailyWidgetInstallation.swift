import Foundation

/// WidgetKit reports configured instances, not whether a missing instance can
/// be added. Check the embedded iOS extension separately from that list.
enum DailyWidgetInstallation: Equatable {
    case added, customOnly, notAdded, missingExtension, unknown

    static func resolve(embedded: Bool?, kinds: [String]?) -> Self {
        if kinds?.contains(MeowneysDailyDigest.standardKind) == true { return .added }
        if kinds?.contains(MeowneysDailyDigest.widgetKind) == true { return .customOnly }
        if embedded == false { return .missingExtension }
        guard embedded == true, kinds != nil else { return .unknown }
        return .notAdded
    }

    /// Signing tools may change the bundle ID. Look for the extension point
    /// under PlugIns, excluding the separate watchOS app and its widgets.
    static func hasWidget(in directory: URL) -> Bool? {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return false
        } catch {
            return nil
        }
        var unreadable = false
        for file in files where file.pathExtension == "appex" {
            guard let data = try? Data(contentsOf: file.appendingPathComponent("Info.plist")),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let ext = plist["NSExtension"] as? [String: Any],
                  let name = ext["NSExtensionPointIdentifier"] as? String else {
                unreadable = true
                continue
            }
            if name == "com.apple.widgetkit-extension" { return true }
        }
        return unreadable ? nil : false
    }
}
