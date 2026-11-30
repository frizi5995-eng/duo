#if DEBUG || DUO_TEST_HOOKS
import UIKit
import DuoCore

/// Test-only sample library (launch argument `-duoSeedDemo`, Debug builds). It exists so that automated UI tests
/// can screenshot realistic, populated screens without the network. It is not compiled into the release IPA.
@MainActor
enum DemoSeeder {

    static func seed(into library: Library, many: Bool = false) {
        guard library.trend(key: "demo:1") == nil else { return }
        let italy = library.collection(named: "Италия 2026")
        let winter = library.collection(named: "Зима")
        let must = library.collection(named: "Обязательно снять")

        let trends: [(String, String, String, String, [TrendCategory], [ItemCollection?], Bool, (CGFloat, CGFloat, CGFloat))] = [
            ("Переход на закате у моря", "Пара идёт навстречу камере, хлопок — и кадр меняется на закат.", "tiktok", "Anna & Max", [.couple, .transition], [italy, must], false, (0.86, 0.52, 0.38)),
            ("Танец на кухне под старую песню", "", "instagram", "kate.home", [.dance, .couple], [must], true, (0.35, 0.42, 0.52)),
            ("Фото в зеркале лифта", "Идея для совместного фото: один держит телефон, второй смотрит в сторону.", "pinterest", "", [.photo], [], false, (0.62, 0.58, 0.50)),
            ("Снежный ангел вдвоём", "Съёмка сверху, медленное приближение.", "tiktok", "winter.vibes", [.couple], [winter], false, (0.72, 0.80, 0.86)),
            ("Паста по рецепту из Рима", "", "youtube", "Italia Squisita", [.food, .travel], [italy], false, (0.80, 0.66, 0.36)),
            ("Угадай мелодию за 3 секунды", "", "instagram", "funny.couple", [.funny, .challenge], [], true, (0.50, 0.40, 0.58)),
        ]
        for (index, t) in trends.enumerated() {
            let item = Trend(urlString: "https://example.com/demo/\(index + 1)", canonicalKey: "demo:\(index + 1)", platformRaw: t.2,
                             createdAt: Date(timeIntervalSinceNow: Double(-index) * 3600))
            item.title = t.0; item.summary = t.1; item.author = t.3
            item.categories = t.4.map { $0.rawValue }
            item.isFilmed = t.6; item.filmedAt = t.6 ? .now : nil
            item.metadataFetchedAt = .now
            item.imageName = makeCover(t.7, portrait: true, library: library)
            library.context.insert(item)
            item.collections = t.5.compactMap { $0 }
        }
        if let first = library.trend(key: "demo:1") {
            first.note = "Снять в Амальфи на второй день"
            // 1.2 details, as the platform would state them.
            first.summary = "Пара идёт навстречу камере, хлопок — и кадр меняется на закат. #sunset #couple #italy"
            first.hashtags = ["sunset", "couple", "italy"]
            first.musicTitle = "Golden Hour — Demo Artist"
            first.durationSeconds = 21
            first.placeName = "Amalfi"
        }
        // One collection per atmosphere, so every theme can be looked at (1.3 screenshots).
        let themed: [(String, [Int])] = [("Новогодние", [3, 6]), ("Романтика", [1, 2]), ("Летние", [1, 5]), ("Весна", [3]),
                                         ("Осень", [2]), ("Италия летом", [5, 1]), ("Италия зимой", [4])]
        for (name, indices) in themed {
            guard let c = library.collection(named: name) else { continue }
            for i in indices { library.trend(key: "demo:\(i)")?.collections.append(c) }
        }
        if many {
            // A long grid for the scrolling test: 400 more cards sharing a handful of covers.
            let covers = trends.compactMap { makeCover($0.7, portrait: true, library: library) }
            for index in 0..<400 {
                let item = Trend(urlString: "https://example.com/many/\(index)", canonicalKey: "demo:many\(index)", platformRaw: "tiktok",
                                 createdAt: Date(timeIntervalSinceNow: -100_000 - Double(index) * 60))
                item.title = "Тренд №\(index + 1)"
                item.metadataFetchedAt = .now
                item.imageName = covers.isEmpty ? nil : covers[index % covers.count]
                library.context.insert(item)
                if let winter { item.collections = [winter] }
            }
            // And a long wishlist for the scrolling measurements.
            for index in 0..<200 {
                let item = WishItem(title: "Желание №\(index + 1)", ownerRaw: WishOwner.partner.rawValue,
                                    urlString: "https://shop.example.com/many/\(index)", canonicalKey: "demo:wmany\(index)",
                                    createdAt: Date(timeIntervalSinceNow: -200_000 - Double(index) * 60))
                item.priceText = "\(19 + index) €"
                item.metadataFetchedAt = .now
                item.imageName = covers.isEmpty ? nil : covers[index % covers.count]
                library.context.insert(item)
            }
        }

        let wishes: [(String, String, String, WishOwner, WishStatus, Int, (CGFloat, CGFloat, CGFloat))] = [
            ("Кольцо с лунным камнем", "129 €", "16 размер, серебро", .partner, .wanted, 2, (0.78, 0.74, 0.70)),
            ("Плёночный фотоаппарат", "240 €", "", .partner, .wanted, 1, (0.30, 0.30, 0.32)),
            ("Шарф из кашемира", "89,90 €", "бежевый", .partner, .bought, 0, (0.84, 0.76, 0.64)),
            ("Наушники", "279 €", "чёрные", .mine, .wanted, 1, (0.20, 0.22, 0.26)),
            ("Проектор для кино дома", "349 €", "", .ours, .wanted, 0, (0.42, 0.46, 0.50)),
        ]
        for (index, w) in wishes.enumerated() {
            let item = WishItem(title: w.0, ownerRaw: w.3.rawValue, urlString: "https://shop.example.com/item/\(index + 1)",
                                canonicalKey: "demo:w\(index + 1)", createdAt: Date(timeIntervalSinceNow: Double(-index) * 5400))
            item.priceText = w.1; item.details = w.2; item.statusRaw = w.4.rawValue; item.priority = w.5
            item.note = index == 0 ? "Сюрприз на годовщину — не показывать" : ""
            item.metadataFetchedAt = .now
            item.imageName = makeCover(w.6, portrait: false, library: library)
            if index == 0 {
                item.fullTitle = "Moonstone Ring, Sterling Silver 925, Rainbow Moonstone"
                item.brand = "Lumi"; item.storeName = "shop.example.com"; item.sizeText = "16"; item.colorText = "Silver"
                item.availabilityRaw = Availability.inStock.rawValue
                item.regularPriceText = "159 €"; item.priceUpdatedAt = .now
            }
            library.context.insert(item)
        }

        let ideas: [(String, String, Bool, [ItemCollection?], (CGFloat, CGFloat, CGFloat)?)] = [
            ("Покататься на коньках", "Каток в парке, вечером с гирляндами", false, [winter], (0.60, 0.72, 0.82)),
            ("Ужин в траттории у Пантеона", "", false, [italy], (0.76, 0.48, 0.34)),
            ("Посмотреть «Римские каникулы»", "", true, [italy], nil),
            ("Фотобудка в центре", "", false, [], nil),
            ("Съездить на выходные к морю", "", false, [], (0.36, 0.56, 0.66)),
        ]
        for (index, i) in ideas.enumerated() {
            let item = Idea(title: i.0, canonicalKey: "", createdAt: Date(timeIntervalSinceNow: Double(-index) * 7200))
            item.details = i.1; item.isDone = i.2; item.doneAt = i.2 ? .now : nil
            item.metadataFetchedAt = .now
            if let color = i.4 { item.imageName = makeCover(color, portrait: false, library: library) }
            library.context.insert(item)
            item.collections = i.3.compactMap { $0 }
        }
        library.save()
    }

    /// A soft two-tone picture standing in for a real cover.
    private static func makeCover(_ rgb: (CGFloat, CGFloat, CGFloat), portrait: Bool, library: Library) -> String? {
        let size = portrait ? CGSize(width: 540, height: 900) : CGSize(width: 700, height: 700)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let top = UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
            let bottom = UIColor(red: rgb.0 * 0.62, green: rgb.1 * 0.62, blue: rgb.2 * 0.66, alpha: 1)
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width * 0.3, y: size.height),
                                                 options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            UIColor.white.withAlphaComponent(0.16).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: size.width * 0.18, y: size.height * 0.2, width: size.width * 0.5, height: size.width * 0.5))
            UIColor.black.withAlphaComponent(0.10).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: size.width * 0.42, y: size.height * 0.34, width: size.width * 0.5, height: size.width * 0.5))
        }
        guard let data = image.jpegData(compressionQuality: 0.9) else { return nil }
        return library.media.saveImage(data)
    }
}
#endif
