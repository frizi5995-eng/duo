import Foundation
import LinkPresentation
import UIKit
import DuoCore

/// Last resort when a page gave Duo no title or no picture: Apple's Link Presentation, the same system component
/// that builds link previews in Messages. It loads the page the way Safari would (so pages that are drawn by
/// scripts still yield a title and an image), runs on the phone, needs no key and is only used when needed.
@MainActor
enum LinkPreviewFallback {

    struct Result {
        var title: String?
        var image: Data?
    }

    static func fetch(_ url: URL, timeout: TimeInterval = 10) async -> Result? {
        guard URLSafety.isAllowed(url) else { return nil }
        let provider = LPMetadataProvider()
        provider.timeout = timeout
        provider.shouldFetchSubresources = true
        let metadata: LPLinkMetadata
        do { metadata = try await provider.startFetchingMetadata(for: url) } catch { return nil }
        var result = Result()
        if let t = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty,
           !Interstitial.isGate(title: t, html: "", hasContentMetadata: true, finalURL: metadata.url) {
            result.title = t
        }
        if let provider = metadata.imageProvider {
            result.image = await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
                provider.loadObject(ofClass: UIImage.self) { object, _ in
                    let data = (object as? UIImage).flatMap { image -> Data? in
                        // Logos and icons are not covers.
                        guard image.size.width * image.scale >= 200, image.size.height * image.scale >= 200 else { return nil }
                        return image.jpegData(compressionQuality: 0.85)
                    }
                    cont.resume(returning: data)
                }
            }
        }
        return (result.title == nil && result.image == nil) ? nil : result
    }
}
