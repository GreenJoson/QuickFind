import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
public final class FileIconCache {
    public static let shared = FileIconCache()

    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 400
    }

    public func icon(for entry: FileEntry) -> NSImage {
        let key: NSString
        if entry.isDirectory {
            if entry.name.hasSuffix(".app") {
                key = entry.path as NSString
            } else {
                key = "__folder__"
            }
        } else {
            let ext = entry.fileExtension
            if ext.isEmpty || ext == "app" || ext == "icns" {
                key = entry.path as NSString
            } else {
                key = ("ext:" + ext) as NSString
            }
        }

        if let cached = cache.object(forKey: key) {
            return cached
        }

        let image: NSImage
        if entry.isDirectory && !entry.name.hasSuffix(".app") {
            image = NSWorkspace.shared.icon(for: .folder)
        } else if !entry.fileExtension.isEmpty && entry.fileExtension != "icns" {
            if let utType = UTType(filenameExtension: entry.fileExtension) {
                image = NSWorkspace.shared.icon(for: utType)
            } else {
                image = NSWorkspace.shared.icon(forFile: entry.path)
            }
        } else {
            image = NSWorkspace.shared.icon(forFile: entry.path)
        }

        image.size = NSSize(width: 24, height: 24)
        cache.setObject(image, forKey: key)
        return image
    }
}
