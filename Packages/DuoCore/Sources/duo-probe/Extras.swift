import Foundation
import DuoCore

/// Fields that exist since 1.2 (the 1.1 measurement replaces this file with a stub).
func probeExtras(_ r: MetadataResolution) -> [String: Any] {
    let md = r.metadata
    var out: [String: Any] = [
        "fullTitle": md.fullTitle ?? NSNull(),
        "blocked": md.isBlocked,
        "sources": md.sources,
        "hashtags": md.media.hashtags,
        "music": md.media.music ?? NSNull(),
        "duration": md.media.durationSeconds ?? NSNull(),
        "brand": md.product?.brand ?? NSNull(),
        "availability": md.product?.availability.rawValue ?? NSNull(),
        "regularPrice": md.product?.price?.regularText ?? NSNull(),
        "isRange": md.product?.price?.isRange ?? false,
        "categories": Classifier.categories(md.classifierInput).map { $0.rawValue },
        "themes": Classifier.themeTags(md.classifierInput).map { $0.rawValue },
    ]
    if let p = md.product { out["color"] = p.color ?? NSNull(); out["size"] = p.size ?? NSNull() }
    return out
}
