import SwiftUI
import UIKit
import DuoCore

enum WishExportFormat: String, CaseIterable, Identifiable {
    case image, pdf, text
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .image: return "Картинка"
        case .pdf: return "PDF"
        case .text: return "Текст"
        }
    }
}

/// One wish as it will be shown to another person: title, price, size/colour, link, picture — nothing else.
struct WishExportRow: Identifiable {
    let id: String
    let item: WishExportItem
    let image: UIImage?
}

@MainActor
enum WishlistExporter {

    static func rows(for wishes: [WishItem], media: MediaStore) -> [WishExportRow] {
        wishes.map { wish in
            WishExportRow(
                id: wish.id,
                item: WishExportItem(title: wish.title.isEmpty ? String(localized: "Без названия") : wish.title,
                                     priceText: wish.priceText, details: wish.details, urlString: wish.urlString),
                image: media.loadImageSync(wish.imageName, thumbnail: true))
        }
    }

    static func text(heading: String, rows: [WishExportRow]) -> String {
        WishlistTextExport.make(heading: heading, items: rows.map { $0.item })
    }

    // MARK: Image

    /// A single tall picture, 390 pt wide at 3x — reads well in any messenger.
    static func image(heading: String, rows: [WishExportRow]) -> UIImage? {
        let renderer = ImageRenderer(content: WishExportCard(heading: heading, rows: rows).frame(width: 390).environment(\.colorScheme, .light))
        renderer.scale = 3
        renderer.isOpaque = true
        return renderer.uiImage
    }

    // MARK: PDF

    /// A4 PDF with real link annotations: tapping a title or its link opens the shop page.
    static func pdf(heading: String, rows: [WishExportRow]) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 44
        let contentWidth = page.width - margin * 2
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: heading, kCGPDFContextCreator as String: "Duo"]
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: format)

        let ink = UIColor(red: 0.13, green: 0.12, blue: 0.11, alpha: 1)
        let secondary = UIColor(red: 0.45, green: 0.43, blue: 0.41, alpha: 1)
        let accent = UIColor(red: 0.80, green: 0.365, blue: 0.231, alpha: 1)
        let headingAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: ink]
        let titleAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: ink]
        let priceAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: accent]
        let detailAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11.5), .foregroundColor: secondary]
        let linkAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10.5), .foregroundColor: accent]

        return renderer.pdfData { ctx in
            var y: CGFloat = 0
            func newPage() { ctx.beginPage(); y = margin }
            func height(_ text: String, _ attrs: [NSAttributedString.Key: Any], width: CGFloat) -> CGFloat {
                ceil((text as NSString).boundingRect(with: CGSize(width: width, height: 4000), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                     attributes: attrs, context: nil).height)
            }

            newPage()
            let headingHeight = height(heading, headingAttrs, width: contentWidth)
            (heading as NSString).draw(in: CGRect(x: margin, y: y, width: contentWidth, height: headingHeight), withAttributes: headingAttrs)
            y += headingHeight + 22

            let thumb: CGFloat = 74
            for row in rows {
                let textX = margin + thumb + 16
                let textWidth = contentWidth - thumb - 16
                let item = row.item
                let titleHeight = height(item.title, titleAttrs, width: textWidth)
                let priceHeight = item.priceText.isEmpty ? 0 : height(item.priceText, priceAttrs, width: textWidth) + 4
                let detailHeight = item.details.isEmpty ? 0 : height(item.details, detailAttrs, width: textWidth) + 4
                let linkText = item.urlString
                let linkHeight = linkText.isEmpty ? 0 : min(height(linkText, linkAttrs, width: textWidth), 28) + 5
                let rowHeight = max(thumb, titleHeight + priceHeight + detailHeight + linkHeight)
                if y + rowHeight > page.height - margin { newPage() }

                let thumbRect = CGRect(x: margin, y: y, width: thumb, height: thumb)
                let clip = UIBezierPath(roundedRect: thumbRect, cornerRadius: 10)
                ctx.cgContext.saveGState()
                clip.addClip()
                if let image = row.image {
                    // Aspect-fill inside the rounded square.
                    let scale = max(thumb / image.size.width, thumb / image.size.height)
                    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                    image.draw(in: CGRect(x: thumbRect.midX - size.width / 2, y: thumbRect.midY - size.height / 2, width: size.width, height: size.height))
                } else {
                    UIColor(red: 0.95, green: 0.93, blue: 0.91, alpha: 1).setFill()
                    clip.fill()
                }
                ctx.cgContext.restoreGState()

                var ty = y
                let titleRect = CGRect(x: textX, y: ty, width: textWidth, height: titleHeight)
                (item.title as NSString).draw(in: titleRect, withAttributes: titleAttrs)
                ty += titleHeight
                if !item.priceText.isEmpty {
                    ty += 4
                    (item.priceText as NSString).draw(in: CGRect(x: textX, y: ty, width: textWidth, height: priceHeight), withAttributes: priceAttrs)
                    ty += priceHeight - 4
                }
                if !item.details.isEmpty {
                    ty += 4
                    (item.details as NSString).draw(in: CGRect(x: textX, y: ty, width: textWidth, height: detailHeight), withAttributes: detailAttrs)
                    ty += detailHeight - 4
                }
                if !linkText.isEmpty, let url = URL(string: linkText) {
                    ty += 5
                    let linkRect = CGRect(x: textX, y: ty, width: textWidth, height: linkHeight - 5)
                    (linkText as NSString).draw(with: linkRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: linkAttrs, context: nil)
                    // Link annotations use PDF coordinates (origin at the bottom-left), unlike drawing.
                    ctx.setURL(url, for: flipped(linkRect, pageHeight: page.height))
                    ctx.setURL(url, for: flipped(titleRect, pageHeight: page.height))
                    ctx.setURL(url, for: flipped(thumbRect, pageHeight: page.height))
                }
                y += rowHeight + 18
            }
        }
    }

    private static func flipped(_ rect: CGRect, pageHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: pageHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: Files for the share sheet

    static func writeTemporary(_ data: Data, name: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do { try data.write(to: url, options: .atomic); return url } catch { return nil }
    }
}

/// The picture that gets shared. Fixed light appearance so it looks the same for the recipient.
struct WishExportCard: View {
    let heading: String
    let rows: [WishExportRow]

    private let ink = Color(red: 0.13, green: 0.12, blue: 0.11)
    private let secondary = Color(red: 0.45, green: 0.43, blue: 0.41)
    private let paper = Color(red: 0.969, green: 0.945, blue: 0.918)
    private let accent = Color(red: 0.80, green: 0.365, blue: 0.231)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(heading)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(ink)
                .padding(.bottom, 18)
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 14) {
                    Group {
                        if let image = row.image {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            Color.white.opacity(0.7).overlay(Image(systemName: "gift").font(.system(size: 22)).foregroundStyle(secondary.opacity(0.6)))
                        }
                    }
                    .frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.item.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if !row.item.priceText.isEmpty {
                            Text(row.item.priceText).font(.system(size: 15, weight: .medium)).foregroundStyle(accent)
                        }
                        if !row.item.details.isEmpty {
                            Text(row.item.details).font(.system(size: 13)).foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if let host = URL(string: row.item.urlString)?.host {
                            Text(LinkClassifier.normalizedHost(host)).font(.system(size: 12)).foregroundStyle(secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(paper)
    }
}
