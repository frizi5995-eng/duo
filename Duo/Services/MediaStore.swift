import UIKit
import ImageIO

/// Pictures and videos as plain files in Application Support/Duo/Media.
/// Every image is stored twice: a full version for detail screens and a small one (`_t`) for grids,
/// so scrolling never decodes large files. Everything stays available offline.
final class MediaStore: @unchecked Sendable {
    static let shared = MediaStore(directory: MediaStore.defaultDirectory)

    let directory: URL
    private let cache = NSCache<NSString, UIImage>()

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Duo", isDirectory: true).appendingPathComponent("Media", isDirectory: true)
    }

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        cache.countLimit = 300
    }

    func url(for name: String) -> URL { directory.appendingPathComponent(name) }

    static func thumbnailName(for name: String) -> String {
        let base = (name as NSString).deletingPathExtension
        return base + "_t.jpg"
    }

    // MARK: Saving

    /// Stores an image (downscaled to a sensible size) and its thumbnail. Returns the file name, or nil if the
    /// data is not an image.
    func saveImage(_ data: Data) -> String? {
        guard let full = Self.downsample(data, maxPixel: 1800), let fullData = full.jpegData(compressionQuality: 0.86) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do {
            try fullData.write(to: url(for: name), options: .atomic)
        } catch {
            return nil
        }
        if let thumb = Self.downsample(data, maxPixel: 520), let thumbData = thumb.jpegData(compressionQuality: 0.8) {
            try? thumbData.write(to: url(for: Self.thumbnailName(for: name)), options: .atomic)
        }
        return name
    }

    /// Copies a video (from the photo picker) into the store. Returns the file name.
    func saveVideo(from source: URL) -> String? {
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased()
        let name = UUID().uuidString + "." + ext
        do {
            try FileManager.default.copyItem(at: source, to: url(for: name))
            return name
        } catch {
            return nil
        }
    }

    func saveVideo(_ data: Data, fileExtension: String) -> String? {
        let name = UUID().uuidString + "." + fileExtension
        do {
            try data.write(to: url(for: name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    func delete(_ name: String?) {
        guard let name, !name.isEmpty else { return }
        try? FileManager.default.removeItem(at: url(for: name))
        let thumb = Self.thumbnailName(for: name)
        try? FileManager.default.removeItem(at: url(for: thumb))
        cache.removeObject(forKey: name as NSString)
        cache.removeObject(forKey: thumb as NSString)
    }

    func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(for: name).path) }

    /// Every file that belongs to an image name (the image itself and its thumbnail, when present).
    func fileNames(for name: String?) -> [String] {
        guard let name, !name.isEmpty else { return [] }
        let thumb = Self.thumbnailName(for: name)
        return [name] + (thumb != name && exists(thumb) ? [thumb] : [])
    }

    // MARK: Loading

    func cachedThumbnail(for name: String) -> UIImage? {
        cache.object(forKey: Self.thumbnailName(for: name) as NSString)
    }

    /// Small version for lists. Decoded off the main thread and cached.
    func thumbnail(for name: String) async -> UIImage? {
        let key = Self.thumbnailName(for: name)
        if let hit = cache.object(forKey: key as NSString) { return hit }
        let thumbURL = url(for: key), fullURL = url(for: name)
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            if let data = try? Data(contentsOf: thumbURL), let img = UIImage(data: data) { return img.preparingForDisplay() ?? img }
            // No thumbnail on disk (restored from an old backup, or it failed to write): make one from the full image.
            guard let data = try? Data(contentsOf: fullURL), let img = MediaStore.downsample(data, maxPixel: 520) else { return nil }
            return img
        }.value
        if let image { cache.setObject(image, forKey: key as NSString) }
        return image
    }

    /// Full version for detail screens.
    func fullImage(for name: String) async -> UIImage? {
        if let hit = cache.object(forKey: name as NSString) { return hit }
        let fileURL = url(for: name)
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: fileURL), let img = UIImage(data: data) else { return nil }
            return img.preparingForDisplay() ?? img
        }.value
        if let image { cache.setObject(image, forKey: name as NSString) }
        return image
    }

    /// Synchronous read for export rendering (already off the scrolling path).
    func loadImageSync(_ name: String?, thumbnail: Bool) -> UIImage? {
        guard let name, !name.isEmpty else { return nil }
        let file = thumbnail && exists(Self.thumbnailName(for: name)) ? Self.thumbnailName(for: name) : name
        guard let data = try? Data(contentsOf: url(for: file)) else { return nil }
        return UIImage(data: data)
    }

    var totalBytes: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    // MARK: Decoding

    /// Decodes straight to the target size with ImageIO: fast, and it never holds the full bitmap in memory.
    static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: cg)
    }
}
