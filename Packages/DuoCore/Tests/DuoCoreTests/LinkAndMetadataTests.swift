import XCTest
@testable import DuoCore

/// Prices use non-breaking spaces so that "1 299 RUB" never wraps; tests compare them with ordinary spaces.
func plain(_ s: String?) -> String? { s?.replacingOccurrences(of: "\u{00A0}", with: " ") }

final class LinkClassifierTests: XCTestCase {

    func testTikTokFullLinkDropsTracking() {
        let link = LinkClassifier.classify(URL(string: "https://www.tiktok.com/@scout2015/video/6718335390845095173?is_from_webapp=1&sender_device=pc")!)
        XCTAssertEqual(link.platform, .tiktok)
        XCTAssertEqual(link.contentID, "6718335390845095173")
        XCTAssertEqual(link.canonicalKey, "tiktok:6718335390845095173")
        XCTAssertEqual(link.url.absoluteString, "https://www.tiktok.com/@scout2015/video/6718335390845095173")
        XCTAssertFalse(link.isShortLink)
    }

    func testTikTokShortLinks() {
        for s in ["https://vm.tiktok.com/ZMabc123/", "https://vt.tiktok.com/ZSxyz/", "https://www.tiktok.com/t/ZTabc/"] {
            let link = LinkClassifier.classify(URL(string: s)!)
            XCTAssertEqual(link.platform, .tiktok, s)
            XCTAssertTrue(link.isShortLink, s)
            XCTAssertNil(link.contentID, s)
        }
    }

    func testInstagramForms() {
        let forms = [
            "https://www.instagram.com/reel/DHbVbT4Jx0c/?igsh=QkFKUkhIdkMzMA%3D%3D",
            "https://www.instagram.com/reels/DHbVbT4Jx0c/",
            "https://www.instagram.com/instagram/reel/DHbVbT4Jx0c/",
            "https://instagram.com/reel/DHbVbT4Jx0c",
        ]
        for s in forms {
            let link = LinkClassifier.classify(URL(string: s)!)
            XCTAssertEqual(link.platform, .instagram, s)
            XCTAssertEqual(link.canonicalKey, "instagram:DHbVbT4Jx0c", s)
            XCTAssertEqual(link.url.absoluteString, "https://www.instagram.com/reel/DHbVbT4Jx0c/", s)
        }
        let post = LinkClassifier.classify(URL(string: "https://www.instagram.com/p/C6q-XdvsU5v/?igsh=XzJR")!)
        XCTAssertEqual(post.canonicalKey, "instagram:C6q-XdvsU5v")
        let share = LinkClassifier.classify(URL(string: "https://www.instagram.com/share/reel/BAbcDEF123")!)
        XCTAssertTrue(share.isShortLink)
    }

    func testYouTubeForms() {
        let forms = [
            "https://www.youtube.com/shorts/xCSifKKaw2M?feature=share&si=AbCdEf123",
            "https://youtu.be/xCSifKKaw2M?si=zzz",
            "https://m.youtube.com/watch?v=xCSifKKaw2M&t=12s",
            "https://www.youtube.com/embed/xCSifKKaw2M",
        ]
        for s in forms {
            XCTAssertEqual(LinkClassifier.classify(URL(string: s)!).canonicalKey, "youtube:xCSifKKaw2M", s)
        }
        XCTAssertEqual(LinkClassifier.classify(URL(string: forms[0])!).url.absoluteString, "https://www.youtube.com/shorts/xCSifKKaw2M")
        XCTAssertEqual(LinkClassifier.classify(URL(string: forms[1])!).url.absoluteString, "https://www.youtube.com/watch?v=xCSifKKaw2M")
    }

    func testPinterestForms() {
        let a = LinkClassifier.classify(URL(string: "https://ru.pinterest.com/pin/858146903966145189/")!)
        let b = LinkClassifier.classify(URL(string: "https://www.pinterest.com/pin/some-nice-slug--858146903966145189/")!)
        let c = LinkClassifier.classify(URL(string: "https://pinterest.de/pin/858146903966145189")!)
        XCTAssertEqual(a.canonicalKey, "pinterest:858146903966145189")
        XCTAssertEqual(b.canonicalKey, a.canonicalKey)
        XCTAssertEqual(c.canonicalKey, a.canonicalKey)
        XCTAssertTrue(LinkClassifier.classify(URL(string: "https://pin.it/4AbCdEf")!).isShortLink)
    }

    func testWebKeyIgnoresTrackingSlashAndCase() {
        let a = LinkClassifier.classify(URL(string: "http://WWW.Example.com/shop/item/?utm_source=x&b=2&a=1&fbclid=zzz#top")!)
        let b = LinkClassifier.classify(URL(string: "https://example.com/shop/item?a=1&b=2")!)
        XCTAssertEqual(a.platform, .web)
        XCTAssertEqual(a.canonicalKey, b.canonicalKey)
        XCTAssertEqual(a.canonicalKey, "web:example.com/shop/item?a=1&b=2")
        XCTAssertEqual(a.url.scheme, "https")
        XCTAssertFalse(a.url.absoluteString.contains("utm_source"))
        // A different query that changes the page is a different item.
        let c = LinkClassifier.classify(URL(string: "https://example.com/shop/item?a=2&b=2")!)
        XCTAssertNotEqual(c.canonicalKey, b.canonicalKey)
    }

    func testFirstURLInText() {
        XCTAssertEqual(LinkClassifier.firstURL(in: "Смотри какой тренд https://vm.tiktok.com/ZMabc/ 😍")?.absoluteString, "https://vm.tiktok.com/ZMabc/")
        XCTAssertEqual(LinkClassifier.firstURL(in: "(https://example.com/a).")?.absoluteString, "https://example.com/a")
        XCTAssertEqual(LinkClassifier.firstURL(in: "instagram.com/reel/ABC123xyz/")?.absoluteString, "https://instagram.com/reel/ABC123xyz/")
        XCTAssertEqual(LinkClassifier.firstURL(in: "https://ru.wikipedia.org/wiki/Тест_(значения)")?.host, "ru.wikipedia.org")
        XCTAssertNil(LinkClassifier.firstURL(in: "просто текст без ссылки"))
        XCTAssertNil(LinkClassifier.firstURL(in: "   "))
    }

    func testSectionSuggestion() {
        func section(_ s: String, price: Bool = false) -> SuggestedSection {
            SectionSuggester.suggest(for: LinkClassifier.classify(URL(string: s)!), hasPrice: price)
        }
        XCTAssertEqual(section("https://vm.tiktok.com/ZMabc/"), .trends)
        XCTAssertEqual(section("https://www.instagram.com/reel/abc/"), .trends)
        XCTAssertEqual(section("https://www.zara.com/de/de/jacke-p02893704.html"), .wishlist)
        XCTAssertEqual(section("https://www.amazon.de/dp/B0CN8XJB15"), .wishlist)
        XCTAssertEqual(section("https://unknown-boutique.example/thing", price: true), .wishlist)
        XCTAssertEqual(section("https://www.tripadvisor.com/Restaurant_Review-xyz"), .ideas)
    }
}

final class MetadataExtractorTests: XCTestCase {

    func testEntitiesAndAttributeOrder() {
        let html = """
        <html><head><title> Caf&eacute; &amp; Bar &#8212; &#x41;&#1071; </title>
        <meta content="Tom &amp; Jerry &quot;live&quot;" property="og:title">
        <meta name='description' content='It&#39;s nice'>
        <link rel="canonical" href="https://example.com/a?b=1&amp;c=2">
        </head></html>
        """
        let page = HTMLMetaParser.parse(html)
        XCTAssertEqual(page.meta["og:title"], "Tom & Jerry \"live\"")
        XCTAssertEqual(page.meta["description"], "It's nice")
        XCTAssertEqual(page.canonical, "https://example.com/a?b=1&c=2")
        XCTAssertEqual(page.title, "Caf&eacute; & Bar — AЯ")   // unknown named entities stay untouched
    }

    func testInstagramTitleSplitsAuthorAndCaption() {
        let html = """
        <meta property="og:title" content="Instagram on Instagram: &quot;If only getting dressed was this easy 🤩🧢🔥 &#10;&#10;Creator @sirowott is all about unique styles. #fyp #style&quot;">
        <meta property="og:description" content="153K likes, 3,834 comments - instagram on March 20, 2025">
        <meta property="og:image" content="https://scontent.cdninstagram.com/v/t51/485182731_n.jpg?stp=dst-jpg&amp;_nc_cat=109">
        """
        let md = MetadataExtractor.fromHTML(html, platform: .instagram, pageURL: URL(string: "https://www.instagram.com/reel/DHbVbT4Jx0c/")!)
        XCTAssertEqual(md.author, "Instagram")
        XCTAssertEqual(md.title, "If only getting dressed was this easy 🤩🧢🔥")
        XCTAssertTrue(md.summary?.contains("Creator @sirowott") ?? false)
        XCTAssertEqual(md.imageURL?.host, "scontent.cdninstagram.com")
        XCTAssertTrue(md.imageURL?.absoluteString.contains("&_nc_cat=109") ?? false)
        XCTAssertFalse(md.isUnavailable)
    }

    func testInstagramWithoutTagsIsUnavailable() {
        let md = MetadataExtractor.fromHTML("<html><head><title>Instagram</title></head></html>", platform: .instagram,
                                            pageURL: URL(string: "https://www.instagram.com/reel/DZZZZZZZZZZ/")!)
        XCTAssertTrue(md.isUnavailable)
        XCTAssertFalse(md.hasContent)
    }

    func testTikTokEmbeddedPostData() {
        let json = """
        {"__DEFAULT_SCOPE__":{"webapp.reflow.video.detail":{"statusCode":0,"itemInfo":{"itemStruct":{"id":"7710348513128828191",\
        "desc":"one TikTok DM sent @Chef Moe to the grocery store with $5 🍽️❤️ #cooking #fyp",\
        "video":{"cover":"https://p16-common-sign.tiktokcdn-eu.com/tos/abc~tplv-tiktokx-origin.image?x-expires=1"},\
        "author":{"uniqueId":"tiktok","nickname":"TikTok"}}}}}}
        """
        let html = "<html><head><title>TikTok - Make Your Day</title></head><body><script id=\"__UNIVERSAL_DATA_FOR_REHYDRATION__\" type=\"application/json\">\(json)</script></body></html>"
        let md = MetadataExtractor.fromHTML(html, platform: .tiktok, pageURL: URL(string: "https://www.tiktok.com/@tiktok/video/7710348513128828191")!)
        XCTAssertEqual(md.author, "TikTok")
        XCTAssertEqual(md.title, "one TikTok DM sent @Chef Moe to the grocery store with $5 🍽️❤️")
        XCTAssertTrue(md.summary?.hasSuffix("#fyp") ?? false)
        XCTAssertEqual(md.imageURL?.host, "p16-common-sign.tiktokcdn-eu.com")
    }

    func testTikTokPreviewAnswerGivesAuthorAndCoverOnly() {
        let html = """
        <meta property="og:title" content="TikTok · Scout, Suki &amp; Stella"><meta property="og:image" content="https://p16.tiktokcdn-eu.com/x~share-card:630:630:20.jpeg?x-expires=1">
        """
        let md = MetadataExtractor.fromHTML(html, platform: .tiktok, pageURL: URL(string: "https://www.tiktok.com/@scout2015/video/6718335390845095173")!)
        XCTAssertEqual(md.author, "Scout, Suki & Stella")
        XCTAssertNil(md.title)      // the caption was not available — nothing is invented
        XCTAssertNil(md.summary)
        XCTAssertNotNil(md.imageURL)
    }

    func testPinterestTitleAndLargerImage() {
        let html = """
        <meta property="og:title" content="Moraine Lake, Banff, Canada | Jackson hole, Banff national park, Pretty places">
        <meta property="og:description" content="This Pin was discovered by Someone.">
        <meta name="og:image" content="https://i.pinimg.com/236x/d4/f4/7f/d4f47fa2fce4c4c28475af5d94972904.jpg">
        """
        let md = MetadataExtractor.fromHTML(html, platform: .pinterest, pageURL: URL(string: "https://www.pinterest.com/pin/1/")!)
        XCTAssertEqual(md.title, "Moraine Lake, Banff, Canada")
        XCTAssertEqual(md.imageURL?.absoluteString, "https://i.pinimg.com/736x/d4/f4/7f/d4f47fa2fce4c4c28475af5d94972904.jpg")
        XCTAssertEqual(md.siteName, "Pinterest")
    }

    func testShopJSONLDPrice() {
        let html = """
        <html><head><title>Fallback title</title>
        <meta property="og:title" content="BILLY Bücherregal, weiß, 80x28x202 cm">
        <meta property="og:image" content="//www.ikea.com/images/billy.jpg">
        <script type="application/ld+json">{"@context":"https://schema.org","@graph":[{"@type":"BreadcrumbList"},
          {"@type":"Product","name":"BILLY","image":["https://www.ikea.com/a.jpg"],"brand":{"@type":"Brand","name":"IKEA"},
           "offers":{"@type":"Offer","price":59.99,"priceCurrency":"EUR"}}]}</script>
        </head></html>
        """
        let md = MetadataExtractor.fromHTML(html, platform: .web, pageURL: URL(string: "https://www.ikea.com/de/de/p/billy/")!)
        XCTAssertEqual(md.fullTitle, "BILLY Bücherregal, weiß, 80x28x202 cm")
        XCTAssertEqual(md.title, "Стеллаж IKEA BILLY")
        XCTAssertEqual(plain(md.priceText), "59,99 €")
        XCTAssertEqual(md.imageURL?.absoluteString, "https://www.ikea.com/images/billy.jpg")
        XCTAssertEqual(md.product?.brand, "IKEA")
        XCTAssertNil(md.author)
    }

    func testShopMetaPriceAndAggregateOffer() {
        let meta = """
        <meta property="og:title" content="Nike Tee"><meta property="product:price:amount" content="1299.00"><meta property="product:price:currency" content="RUB">
        """
        XCTAssertEqual(plain(MetadataExtractor.fromHTML(meta, platform: .web, pageURL: URL(string: "https://shop.example/p/1")!).priceText), "1 299 ₽")
        let aggregate = """
        <script type="application/ld+json">[{"@type":["Product"],"name":"Wallet","offers":{"@type":"AggregateOffer","lowPrice":"24.50","highPrice":"31","priceCurrency":"USD"}}]</script>
        """
        let md = MetadataExtractor.fromHTML(aggregate, platform: .web, pageURL: URL(string: "https://www.etsy.com/listing/1")!)
        XCTAssertEqual(md.title, "Wallet")
        // Several sellers, no way to tell which one is meant: an honest range, not the minimum.
        XCTAssertEqual(plain(md.priceText), "24,50–31 $")
    }

    func testPagesWithoutPriceHaveNone() {
        let md = MetadataExtractor.fromHTML("<title>Just an article</title><meta name=\"description\" content=\"About things\">",
                                            platform: .web, pageURL: URL(string: "https://example.com/a")!)
        XCTAssertEqual(md.title, "Just an article")
        XCTAssertEqual(md.summary, "About things")
        XCTAssertNil(md.priceText)
        XCTAssertNil(md.imageURL)
    }

    func testOEmbed() {
        let json = #"{"title":"soooo mini 🥧","author_name":"YouTube","provider_name":"YouTube","thumbnail_url":"https://i.ytimg.com/vi/xCSifKKaw2M/hq2.jpg","html":"<iframe></iframe>"}"#
        let md = MetadataExtractor.fromOEmbed(Data(json.utf8))
        XCTAssertEqual(md?.title, "soooo mini 🥧")
        XCTAssertEqual(md?.author, "YouTube")
        XCTAssertEqual(md?.imageURL?.lastPathComponent, "hq2.jpg")
        // TikTok currently answers without title or thumbnail: that must read as "no content", not as garbage.
        let bare = MetadataExtractor.fromOEmbed(Data(#"{"version":"1.0","type":"video","provider_name":"TikTok","html":"<blockquote></blockquote>"}"#.utf8))
        XCTAssertNil(bare?.title)
        XCTAssertNil(bare?.imageURL)
        XCTAssertNil(MetadataExtractor.fromOEmbed(Data("Bad Request".utf8)))
    }

    func testShortTitle() {
        XCTAssertEqual(MetadataExtractor.shortTitle("Great idea #fyp #couple"), "Great idea")
        XCTAssertEqual(MetadataExtractor.shortTitle("\n\nSecond line wins\nthird"), "Second line wins")
        let long = String(repeating: "word ", count: 40)
        let cut = MetadataExtractor.shortTitle(long)
        XCTAssertTrue(cut.hasSuffix("…"))
        XCTAssertLessThanOrEqual(cut.count, 81)
        XCTAssertEqual(MetadataExtractor.shortTitle("#onlytag"), "#onlytag")
    }

    func testPriceText() {
        XCTAssertEqual(plain(PriceText.format(amount: "129.990", currency: "EUR")), "129,99 €")
        XCTAssertEqual(plain(PriceText.format(amount: "1299", currency: "rub")), "1 299 ₽")
        XCTAssertEqual(plain(PriceText.format(amount: "1,299.00", currency: "USD")), "1 299 $")
        XCTAssertEqual(plain(PriceText.format(amount: "1.299,50", currency: "EUR")), "1 299,50 €")
        XCTAssertEqual(plain(PriceText.format(amount: "49,9", currency: nil)), "49,90")
        XCTAssertEqual(plain(PriceText.format(amount: "12", currency: "XYZ")), "12 XYZ")
        XCTAssertEqual(plain(PriceText.format(amount: "от 500", currency: "RUB")), "от 500 ₽")
    }

    func testCategorySuggestions() {
        XCTAssertEqual(CategorySuggester.suggest(title: "Couple dance trend", summary: "#couplegoals try this with your boyfriend #dance"), [.couple, .dance])
        XCTAssertEqual(CategorySuggester.suggest(title: "Идея для фото с парнем", summary: "позы для фотосессии вдвоём"), [.photo, .couple])
        XCTAssertEqual(CategorySuggester.suggest(title: "Best vacation ever", summary: nil), [.travel])   // "cat" inside "vacation" is not a pet
        XCTAssertEqual(CategorySuggester.suggest(title: nil, summary: nil), [])
        XCTAssertEqual(CategorySuggester.suggest(title: "Quarterly report", summary: "numbers"), [])
    }

    func testTextDecodingFallbacks() {
        XCTAssertEqual(HTMLMetaParser.decodeText(Data("ok".utf8), contentType: nil), "ok")
        #if canImport(Darwin)
        // "Привет" in Windows-1251, as older Russian shops still serve it.
        let cp1251 = Data("<title>".utf8) + Data([0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2]) + Data("</title>".utf8)
        XCTAssertEqual(HTMLMetaParser.parse(HTMLMetaParser.decodeText(cp1251, contentType: "text/html; charset=windows-1251")).title, "Привет")
        #endif
    }
}
