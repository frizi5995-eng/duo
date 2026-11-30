import XCTest
@testable import DuoCore

final class TitleShortenerTests: XCTestCase {

    func testUserExamples() {
        XCTAssertEqual(TitleShortener.shorten("Jean Paul Gaultier Le Beau Eau de Toilette 125 ml — мужская туалетная вода"), "JPG Le Beau")
        XCTAssertEqual(TitleShortener.shorten("Pandora Moments Sterling Silver Heart Charm Bracelet"), "Браслет Pandora Moments")
        XCTAssertEqual(TitleShortener.shorten("Pandora Moments Sterling Silver Heart Charm Bracelet", language: .en), "Bracelet Pandora Moments")
    }

    func testSpecificModelNeedsNoType() {
        XCTAssertEqual(TitleShortener.shorten("Apple AirPods Pro 2"), "Apple AirPods Pro 2")
        XCTAssertEqual(TitleShortener.shorten("Sony WH-1000XM5 Wireless Headphones Black"), "Sony WH-1000XM5")
        XCTAssertEqual(TitleShortener.shorten("JBL Tune 310C, Blue", brand: "JBL"), "JBL Tune 310C")
        XCTAssertEqual(TitleShortener.shorten("Le Labo Santal 33 Eau de Parfum 50 ml"), "Le Labo Santal 33")
    }

    func testAmbiguousModelKeepsTheType() {
        XCTAssertEqual(TitleShortener.shorten("BILLY grāmatplaukts, baltā krāsā, 80x28x202 cm", brand: "IKEA"), "Стеллаж IKEA BILLY")
        XCTAssertEqual(TitleShortener.shorten("IKEA BILLY Bookcase, white, 80x28x202 cm", language: .en), "Shelf IKEA BILLY")
    }

    func testSubBrandAndCaps() {
        XCTAssertEqual(TitleShortener.shorten("AIR FORCE 1 UNISEX - Trainers - white/university red", brand: "Nike Sportswear"), "Nike Air Force 1")
    }

    func testBrandSpellingDifferences() {
        XCTAssertEqual(TitleShortener.shorten("De'Longhi Magnifica S ECAM22.110.B kafijas automāts", brand: "DeLonghi"), "Кофемашина De'Longhi Magnifica")
    }

    func testUnknownWordsAreNotMangled() {
        XCTAssertEqual(TitleShortener.shorten("Подарочный сертификат"), "Подарочный сертификат")
        XCTAssertEqual(TitleShortener.shorten("   "), "")
        let long = TitleShortener.shorten("Supercalifragilisticexpialidocious Extraordinarily Wonderful Magnificent Thing")
        XCTAssertLessThanOrEqual(long.count, 42)
        XCTAssertFalse(long.isEmpty)
    }

    func testSizesAndCodesAreNotModels() {
        XCTAssertTrue(TitleShortener.isSize("125ml"))
        XCTAssertTrue(TitleShortener.isSize("80x28x202"))
        XCTAssertTrue(TitleShortener.isSize("XL"))
        XCTAssertFalse(TitleShortener.isSize("1"), "a model number is not a size")
        XCTAssertFalse(TitleShortener.isSize("33"))
        XCTAssertTrue(TitleShortener.isCode("BJ551B10"))
        XCTAssertTrue(TitleShortener.isCode("559522C00"))
        XCTAssertFalse(TitleShortener.isCode("310C"))
        XCTAssertFalse(TitleShortener.isCode("WH-1000XM5"))
    }
}

final class ClassifierTests: XCTestCase {

    private func input(_ title: String, text: String? = nil, tags: [String] = [], place: String? = nil) -> Classifier.Input {
        Classifier.Input(title: title, text: text, hashtags: tags, place: place)
    }

    /// Labelled examples in Russian, English, Latvian and Italian. `nil` = no atmosphere at all.
    private var corpus: [(Classifier.Input, ThemeTag?)] {[
        (input("Snowy cabin weekend", tags: ["snow", "cabin"]), .winter),
        (input("Первый снег в парке"), .winter),
        (input("Катаемся на лыжах в Альпах"), .winter),
        (input("Ziemas pastaiga mežā"), .winter),
        (input("Neve a Cortina", text: "sciare tutto il giorno"), .winter),
        (input("Christmas market in Vienna"), .christmas),
        (input("Рождественский ужин"), .christmas),
        (input("Natale in famiglia"), .christmas),
        (input("Ziemassvētku tirdziņš Rīgā"), .christmas),
        (input("Как украсить ёлку", tags: ["новыйгод"]), .christmas),
        (input("Date night ideas for couples"), .romance),
        (input("Свидание на крыше"), .romance),
        (input("Appuntamento romantico a Roma"), .romance),
        (input("Romantisks vakars divatā"), .romance),
        (input("Beach day", tags: ["summer"]), .summer),
        (input("Лето на море"), .summer),
        (input("Pludmale un saule"), .summer),
        (input("Gelato in spiaggia"), .summer),
        (input("Cherry blossom picnic"), .spring),
        (input("Весенний букет тюльпанов"), .spring),
        (input("Pavasara ziedi"), .spring),
        (input("Fiori di primavera"), .spring),
        (input("Autumn leaves walk"), .autumn),
        (input("Осенний лес"), .autumn),
        (input("Zucca di Halloween"), .autumn),
        (input("Rudens pastaiga"), .autumn),
        (input("Weekend in Rome"), .italy),
        (input("Поездка в Италию"), .italy),
        (input("Morning walk", place: "Canazei"), .italy),
        (input("Road trip along the coast"), .travel),
        (input("Ceļojums uz kalniem"), .travel),
        (input("Quarterly report"), nil),
        (input("Best pasta recipe"), nil),
        (input("10 лет вместе"), nil),
        (input("Fall down the stairs funny"), nil),
        (input("Morning coffee routine"), nil),
        (input("Lovely sweater"), nil),
        (input("Котлеты по-домашнему"), nil),
    ]}

    func testThemeAccuracyOnLabelledCorpus() {
        var correct = 0
        var failures: [String] = []
        for (inp, expected) in corpus {
            let tags = Classifier.themeTags(inp)
            let ok = expected.map { tags.contains($0) } ?? tags.isEmpty
            if ok { correct += 1 } else { failures.append("\(inp.title ?? "") → \(tags.map(\.rawValue)) (expected \(expected?.rawValue ?? "none"))") }
        }
        let accuracy = Double(correct) / Double(corpus.count)
        print("DUO-METRIC classifier.theme.accuracy=\(String(format: "%.3f", accuracy)) n=\(corpus.count)")
        XCTAssertGreaterThanOrEqual(accuracy, 0.9, failures.joined(separator: "\n"))
        // Negatives must stay clean: a false theme is worse than a missing one.
        let falsePositives = corpus.filter { $0.1 == nil && !Classifier.themeTags($0.0).isEmpty }
        XCTAssertTrue(falsePositives.isEmpty, falsePositives.map { $0.0.title ?? "" }.joined(separator: ", "))
    }

    func testWholeWordsOnly() {
        XCTAssertFalse(Classifier.categories(input("Best vacation ever")).contains(.pets), "cat inside vacation")
        XCTAssertEqual(Classifier.categories(input("Котик спит на солнце")), [.pets])
        XCTAssertFalse(Classifier.categories(input("Котлеты рецепт")).contains(.pets))
        XCTAssertFalse(Classifier.themeTags(input("10 лет вместе")).contains(.summer), "лет = years")
        XCTAssertTrue(Classifier.themeTags(input("Летний вечер")).contains(.summer))
    }

    func testHashtagsAreStrongAndSplit() {
        XCTAssertEqual(Classifier.hashtagWords("WinterWonderland"), ["winterwonderland", "winter", "wonderland"])
        XCTAssertEqual(Classifier.hashtagWords("ski_trip"), ["ski_trip", "ski", "trip"])
        XCTAssertTrue(Classifier.themeTags(input("Our weekend", tags: ["italytravel"])).contains(.italy))
    }

    func testCategories() {
        XCTAssertEqual(Classifier.categories(input("Pasta carbonara recipe")), [.food])
        XCTAssertTrue(Classifier.categories(input("Outfit ideas", tags: ["ootd"])).contains(.style))
        XCTAssertEqual(Classifier.categories(input("Quarterly report")), [])
        let trend = input("Our first winter date in the Dolomites", tags: ["ski", "couple"], place: "Canazei")
        let cats = Classifier.categories(trend)
        XCTAssertTrue(cats.contains(.couple), "\(cats)")
        XCTAssertTrue(cats.contains(.travel), "\(cats)")
        XCTAssertLessThanOrEqual(cats.count, 2)
    }
}

final class ThemeTests: XCTestCase {

    func testUserExamples() {
        XCTAssertEqual(ThemeDetector.theme(name: "Италия зимой"), .alpine, "Italy + winter is an alpine winter")
        XCTAssertEqual(ThemeDetector.theme(name: "Новый год"), .christmas)
        XCTAssertEqual(ThemeDetector.theme(name: "Романтические тренды"), .romance)
        XCTAssertEqual(ThemeDetector.theme(name: "Летнее путешествие"), .summer)
        XCTAssertEqual(ThemeDetector.theme(name: "Осенние свидания"), .autumn)
    }

    func testPlaceRefinesTheSeason() {
        XCTAssertEqual(ThemeDetector.theme(name: "Италия летом"), .mediterranean)
        XCTAssertEqual(ThemeDetector.theme(name: "Amalfi estate"), .mediterranean)
        XCTAssertEqual(ThemeDetector.theme(name: "Ski Dolomiti"), .alpine)
        XCTAssertEqual(ThemeDetector.theme(name: "Горы"), .alpine)
        XCTAssertEqual(ThemeDetector.theme(name: "Зимние"), .winter)
        XCTAssertEqual(ThemeDetector.theme(name: "Новогодние"), .christmas)
        XCTAssertEqual(ThemeDetector.theme(name: "Летние"), .summer)
        XCTAssertEqual(ThemeDetector.theme(name: "Весенние"), .spring)
        XCTAssertEqual(ThemeDetector.theme(name: "Осенние"), .autumn)
        XCTAssertEqual(ThemeDetector.theme(name: "Романтические"), .romance)
        XCTAssertEqual(ThemeDetector.theme(name: "Путешествия"), .travel)
        XCTAssertEqual(ThemeDetector.theme(name: "Ziemas brīvdienas"), .winter)
        XCTAssertEqual(ThemeDetector.theme(name: "Natale"), .christmas)
        // A neutral name: the content decides, and a combination of seasons and places still counts.
        let skiTrip = (0..<4).map { _ in Classifier.Input(title: "Skiing day", hashtags: ["ski", "dolomites"], place: "Canazei") }
        XCTAssertEqual(ThemeDetector.theme(name: "Наш февраль", itemTexts: skiTrip), .alpine)
        // A season in the name wins over the content; the content still upgrades a plain travel name.
        let italian = (0..<4).map { _ in Classifier.Input(title: "Pasta in Roma", hashtags: ["italy"], place: "Roma") }
        XCTAssertEqual(ThemeDetector.theme(name: "Летние", itemTexts: italian), .summer)
        XCTAssertEqual(ThemeDetector.theme(name: "Италия летом", itemTexts: italian), .mediterranean)
        XCTAssertEqual(ThemeDetector.theme(name: "Италия 2026", itemTexts: skiTrip), .alpine)
    }

    func testOtherNames() {
        XCTAssertEqual(ThemeDetector.theme(name: "Italy 2026"), .travel)
        XCTAssertEqual(ThemeDetector.theme(name: "Christmas in Italy"), .christmas)
        XCTAssertEqual(ThemeDetector.theme(name: "Весна"), .spring)
        XCTAssertEqual(ThemeDetector.theme(name: "Подарки"), .neutral)
        XCTAssertEqual(ThemeDetector.theme(name: "Wishlist"), .neutral)
        XCTAssertEqual(ThemeDetector.theme(name: ""), .neutral)
    }

    func testContentDecidesWhenTheNameIsNeutral() {
        let snowy = (0..<5).map { _ in Classifier.Input(title: "Snow day", hashtags: ["snow", "winter"]) }
        XCTAssertEqual(ThemeDetector.theme(name: "Наши выходные", itemTexts: snowy), .winter)
        // One snowy item among many unrelated ones is not enough.
        let mixed = [Classifier.Input(title: "Snow day", hashtags: ["snow"])] + (0..<6).map { _ in Classifier.Input(title: "Pasta recipe") }
        XCTAssertEqual(ThemeDetector.theme(name: "Наши выходные", itemTexts: mixed), .neutral)
    }

    func testAllThemesAreDistinct() {
        XCTAssertEqual(Set(CollectionTheme.concrete.map(\.rawValue)).count, 12)
        XCTAssertNil(CollectionTheme(rawValue: "something-from-a-newer-version"))
        XCTAssertFalse(CollectionTheme.concrete.contains(.auto))
    }
}

final class CollectionMatcherTests: XCTestCase {

    let collections = [
        CollectionMatcher.Candidate(id: "winter", name: "Зима"),
        CollectionMatcher.Candidate(id: "italy", name: "Италия 2026"),
        CollectionMatcher.Candidate(id: "food", name: "Рецепты"),
    ]

    func testConfidentMatchesForAClearTrend() {
        let trend = Classifier.Input(title: "Our first winter date in the Dolomites ❄️ who else is going skiing this year?",
                                     text: "Our first winter date in the Dolomites ❄️ who else is going skiing this year? #ski #winterwonderland #couple",
                                     hashtags: ["ski", "winterwonderland", "couple"], place: "Canazei")
        let m = CollectionMatcher.matches(for: trend, in: collections)
        XCTAssertEqual(Set(m.filter(\.confident).map(\.id)), ["winter", "italy"])
        XCTAssertFalse(m.contains { $0.id == "food" })
    }

    func testWeakEvidenceIsOnlySuggested() {
        let m = CollectionMatcher.matches(for: Classifier.Input(title: "Winter walk"), in: collections)
        XCTAssertEqual(m.first?.id, "winter")
        XCTAssertEqual(m.first?.confident, false)
        XCTAssertTrue(CollectionMatcher.matches(for: Classifier.Input(title: "Quarterly report"), in: collections).isEmpty)
    }

    func testLiteralNameWord() {
        let m = CollectionMatcher.matches(for: Classifier.Input(title: "Лучшие рецепты пасты", hashtags: ["рецепты"]), in: collections)
        XCTAssertEqual(m.first?.id, "food")
        XCTAssertEqual(m.first?.confident, true)
    }

    func testNoCollectionsNoMatches() {
        XCTAssertTrue(CollectionMatcher.matches(for: Classifier.Input(title: "Snow"), in: []).isEmpty)
        XCTAssertTrue(CollectionMatcher.matches(for: Classifier.Input(title: "Snow"), in: [.init(id: "x", name: "Мои идеи")]).isEmpty)
    }
}

final class SafetyAndTextTests: XCTestCase {

    func testURLSafety() {
        for ok in ["https://www.tiktok.com/@a/video/1", "http://example.lv/a", "https://8.8.8.8/", "https://shop.example.com:443/p"] {
            XCTAssertTrue(URLSafety.isAllowed(URL(string: ok)!), ok)
        }
        for bad in ["file:///etc/passwd", "ftp://example.com/a", "http://localhost/", "http://127.0.0.1/", "http://10.0.0.5/",
                    "http://192.168.1.1/admin", "http://172.20.1.1/", "http://169.254.169.254/latest", "http://100.100.1.1/",
                    "http://router.local/", "http://printer/", "http://[::1]/", "http://[fd00::1]/", "https://example.com:22/",
                    "http://127.1/", "http://0x7f.0.0.1/", "http://2130706433/", "http://0177.0.0.1/", "javascript:alert(1)"] {
            XCTAssertFalse(URL(string: bad).map(URLSafety.isAllowed) ?? false, bad)
        }
    }

    func testInterstitials() {
        XCTAssertTrue(Interstitial.isGate(title: "Just a moment...", html: "", hasContentMetadata: false, finalURL: nil))
        XCTAssertTrue(Interstitial.isGate(title: "Access Denied", html: "", hasContentMetadata: true, finalURL: nil))
        XCTAssertTrue(Interstitial.isGate(title: "Shop", html: "<script src=/cdn-cgi/challenge-platform/x>", hasContentMetadata: false, finalURL: nil))
        XCTAssertTrue(Interstitial.isGate(title: "Anything", html: "", hasContentMetadata: true, finalURL: URL(string: "https://consent.youtube.com/m?continue=x")))
        XCTAssertFalse(Interstitial.isGate(title: "YouTube", html: "", hasContentMetadata: true, finalURL: nil), "a video page titled YouTube with og tags")
        XCTAssertTrue(Interstitial.isGate(title: "Instagram", html: "<html></html>", hasContentMetadata: false, finalURL: nil))
        XCTAssertFalse(Interstitial.isGate(title: "Wool Mittens", html: "<form class=g-recaptcha>", hasContentMetadata: true, finalURL: nil))
    }

    /// Found on real pages during the 1.2 measurement.
    func testRealWorldTitles() {
        XCTAssertTrue(Interstitial.isGate(title: "Down for maintenance / H&M", html: "", hasContentMetadata: true, finalURL: nil))
        // Breadcrumbs in <title>: the <h1> is the product name.
        let crumbs = MetadataExtractor.fromHTML(
            "<title>Lenovo GM2 pro wireless headphones - Austiņas - Austiņas - Skaņa &amp; Mikrofoni -</title>"
            + "<h1 class=\"product-title\">Lenovo GM2 pro wireless headphones <span>(new)</span></h1>",
            platform: .web, pageURL: URL(string: "https://www.pro-mix.lv/lv/item-72789/")!)
        XCTAssertEqual(crumbs.fullTitle, "Lenovo GM2 pro wireless headphones")
        // oEmbed captions get the short card title; the caption is kept.
        let o = MetadataExtractor.fromOEmbed(Data(#"{"title":"soooo mini 🥧 which pies did you get right @KC.crafts.and.creations #shorts"}"#.utf8))
        XCTAssertEqual(o?.title, "soooo mini 🥧 which pies did you get right")
        XCTAssertEqual(o?.fullTitle, "soooo mini 🥧 which pies did you get right @KC.crafts.and.creations #shorts")
        XCTAssertEqual(TitleShortener.shorten("Standard Rug Pad", brand: "Ruggable", language: .en), "Rug pad Ruggable Standard")
    }

    func testHashtags() {
        XCTAssertEqual(TextTools.hashtags(in: "Hello #Winter #winter #2024 and #ski_trip! mail@x.com&#38;"), ["Winter", "ski_trip"])
        XCTAssertEqual(TextTools.hashtags(in: "без тегов"), [])
        XCTAssertEqual(TextTools.hashtags(in: "#зима #Рига"), ["зима", "Рига"])
    }

    func testISODuration() {
        XCTAssertEqual(TextTools.isoDuration("PT1M2S"), 62)
        XCTAssertEqual(TextTools.isoDuration("PT58S"), 58)
        XCTAssertEqual(TextTools.isoDuration("P0DT1H"), 3600)
        XCTAssertEqual(TextTools.isoDuration("58"), 58)
        XCTAssertNil(TextTools.isoDuration("PT0S"))
        XCTAssertNil(TextTools.isoDuration("soon"))
    }

    func testCondenseKeepsTheMeaningfulPart() {
        let caption = "Summer in Positano 🍋\n\nBest gelato of the trip. Go early! #italy #summer\n#a #b #c #d\nhttps://example.com/link"
        XCTAssertEqual(TextTools.condense(caption), "Summer in Positano 🍋 Best gelato of the trip.")
        XCTAssertEqual(TextTools.condense("#only #tags #here"), "")
        XCTAssertEqual(TextTools.condense("Try this #Italy trip idea"), "Try this Italy trip idea")
        let long = String(repeating: "word ", count: 100)
        XCTAssertLessThanOrEqual(TextTools.condense(long).count, 221)
    }

    func testShortCaptionTitle() {
        XCTAssertEqual(TextTools.shortCaptionTitle("Great idea #fyp #couple"), "Great idea")
        XCTAssertEqual(TextTools.shortCaptionTitle("Line one\nLine two"), "Line one")
        XCTAssertEqual(TextTools.shortCaptionTitle("Ends with a dot."), "Ends with a dot")
    }

    func testPriceRangeDisplay() {
        XCTAssertEqual(plain(PriceInfo(low: 24.5, high: 31, currency: "USD").displayText), "24,50–31 $")
        XCTAssertEqual(plain(PriceInfo(amount: 899, currency: "EUR").displayText), "899 €")
        XCTAssertEqual(plain(PriceInfo(amount: 89.9, regular: 129, currency: "EUR").regularText), "129 €")
        XCTAssertFalse(PriceInfo().isValid)
        XCTAssertNil(PriceInfo().displayText)
    }
}
