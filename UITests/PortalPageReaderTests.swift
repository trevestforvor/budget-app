import WebKit
import XCTest

/// Exercise real WebKit layout and isolated script execution with a local, simulated response.
@MainActor
final class PortalPageReaderTests: XCTestCase {
    private func inspect(_ body: String) async throws -> PortalPageReader.Tiles? {
        let page = WebPage()
        let url = try XCTUnwrap(URL(string: "https://secure.bank.example/dashboard"))
        for try await _ in page.load(simulatedRequest: URLRequest(url: url), responseHTML: body) {}
        return try await PortalPageReader.scan(page, domain: "bank.example", findList: true)
    }

    func testListDiscoveryIsReadOnlyAndScoped() async throws {
        let unsafe = """
        <a href="https://outside.example/offers">View offers</a>
        <a href="https://other.bank.example/offers">View offers</a>
        <a href="/offers?enroll=yes">See all offers</a>
        <a href="/activate/offers">See all offers</a>
        <a href="/offers/add">See all offers</a>
        <a href="/offers">Add to card</a>
        <a hidden href="/offers">View offers</a>
        <button onclick="document.body.innerHTML='changed'">See all offers</button>
        <article><h3>Gallery</h3>Get $10 back</article>
        """
        let controls = try await inspect(unsafe)
        XCTAssertNil(controls?.listURL)
        XCTAssertEqual(controls?.listLabel, "See all offers")
        XCTAssertEqual(controls?.blocks, ["Gallery\nGet $10 back"])
        let amex = "<section><h2>Amex Offers &amp; Benefits</h2><a href='/en-us/account/offers'>View All</a></section>"
        let found = try await inspect(unsafe + amex)
        XCTAssertEqual(found?.listURL?.absoluteString, "https://secure.bank.example/en-us/account/offers")
        XCTAssertEqual(found?.expandsOffers, true)
        let multiple = try await inspect(amex + "<a href='/card-benefits'>Card benefits</a>")
        XCTAssertNil(multiple?.listURL)
    }

    func testMobileLayoutsAndSignInInWebComponent() async throws {
        let body = """
        <button aria-label="Bookshop, 15% cash back">Details</button>
        <div class="deal"><img alt="Gallery logo" width="28" height="28"><span>Spend $20, get $5 back</span></div>
        <div class="reward"><span>Corner Shop</span> <span>10% back</span></div>
        <div id="container"></div>
        <script>
          const root = document.querySelector('#container').attachShadow({mode:'open'});
          root.innerHTML = '<article><h3>City Bike</h3><p>$4 of $10 used</p></article>';
        </script>
        """
        let result = try await inspect(body)
        let tiles = try XCTUnwrap(result)
        XCTAssertEqual(Set(tiles.blocks), ["Bookshop\n15% cash back", "Gallery\nSpend $20, get $5 back",
                                           "Corner Shop\n10% back", "City Bike\n$4 of $10 used"])
        let challenge = try await inspect(body + "<script>root.innerHTML += '<input autocomplete=one-time-code>';</script>")
        XCTAssertNil(challenge)
    }

    func testReadOnlyTiles() async throws {
        let page = WebPage()
        let url = try XCTUnwrap(URL(string: "https://bank.example/offers"))
        let html = """
        <h1>Everyday Platinum ••1234</h1>
        <div>Unrelated private text</div>
        <section class="benefits">
            <h2>Available benefits</h2>
            <article><h3>Bike pass</h3><p>$5 of $20 used this month</p></article>
            <div class="offer"><h3>Bookshop</h3><p>15% back</p>
                <button onclick="this.innerText='Activated'">Add to card</button></div>
            <article>Transit credit<div role="progressbar" aria-valuetext="$1 of $15 used"></div></article>
            <article style="display:none"><h3>Hidden</h3><p>$45 of $50</p></article>
            <article aria-hidden="true"><h3>Hidden</h3><p>$15 of $30</p></article>
        </section>
        <form><article>User info<br>$1 of $3</article></form>
        """
        for try await _ in page.load(simulatedRequest: URLRequest(url: url), responseHTML: html) {}
        let result = try await PortalPageReader.scan(page, domain: "bank.example")
        let tiles = try XCTUnwrap(result)
        XCTAssertEqual(tiles.headers, ["Everyday Platinum ••1234"])
        XCTAssertEqual(tiles.blocks.count, 3)
        XCTAssertTrue(tiles.blocks.contains { $0.contains("Transit credit") && $0.contains("$1 of $15") })
        XCTAssertTrue(tiles.blocks.contains { $0.contains("Bike pass") && $0.contains("$5 of $20") })
        XCTAssertTrue(tiles.blocks.contains { $0.contains("Bookshop") && $0.contains("Add to card") })
        let wrongSite = try await PortalPageReader.scan(page, domain: "other.example")
        XCTAssertNil(wrongSite)

        let login = html + "<form><input type='password'></form>"
        for try await _ in page.load(simulatedRequest: URLRequest(url: url), responseHTML: login) {}
        let duringLogin = try await PortalPageReader.scan(page, domain: "bank.example")
        XCTAssertNil(duringLogin)
    }

    func testBenefitActivityAndTitleAmounts() async throws {
        let result = try await inspect("""
        <h1>Benefits Activity</h1>
        <div><div><h3>$200 Travel Credit</h3></div>
            <div><div role="progressbar" aria-valuetext="$35 of $200 used this year"></div></div>
        </div>
        <article><h3>$120 Dining Credit</h3><div>$6 of $10 used this month</div></article>
        <article><h3>$150 Local Credit</h3><div>$115 remaining this year</div></article>
        <article><h3>$100 Example Credit</h3><progress value="75" max="100"></progress></article>
        """)
        let tiles = try XCTUnwrap(result)
        XCTAssertTrue(tiles.signals.benefits)
        XCTAssertFalse(tiles.signals.rewardsActivity)
        XCTAssertEqual(tiles.signals.progressBars, 2)
        XCTAssertEqual(Set(tiles.blocks), ["$200 Travel Credit\n$35 of $200 used this year",
                                           "$120 Dining Credit\n$6 of $10 used this month",
                                           "$150 Local Credit\n$115 remaining this year"])
    }

    func testRewardsActivityIsDistinctFromBenefitUsage() async throws {
        let result = try await inspect("""
        <h1>Rewards Activity</h1>
        <article><h3>Membership Rewards</h3><span>10,000 points earned</span></article>
        """)
        let tiles = try XCTUnwrap(result)
        XCTAssertTrue(tiles.signals.rewardsActivity)
        XCTAssertFalse(tiles.signals.benefits)
        XCTAssertTrue(tiles.blocks.isEmpty)
    }

    func testAmexOpensActivityOnlyOnRequestAndReadsCreditRows() async throws {
        let page = WebPage()
        let url = try XCTUnwrap(URL(string: "https://global.americanexpress.com/card-benefits/view-all"))
        let html = """
        <button>• 12345</button>
        <button>Browse Benefits</button>
        <button type="button" onclick="document.querySelector('main').hidden=false">View Benefits Activity</button>
        <main hidden>
          <section><h3>Spend Tracker</h3><progress></progress>$4 Spent $16 To Go</section>
          <h2>Credit Earned</h2>
          <section>
            <h3>$240 Sample Credit</h3><div>Earned this Year: $77.11</div>
            <div><div role="progressbar"></div><span>$15 Earned Oct - Dec</span> <b>$45 To Go</b></div>
            <p>Get up to $60 back quarterly.</p>
          </section>
          <button onclick="document.body.remove()">Enroll</button>
        </main>
        """
        for try await _ in page.load(simulatedRequest: URLRequest(url: url), responseHTML: html) {}
        let browse = try await PortalPageReader.scan(page, domain: "americanexpress.com")
        XCTAssertEqual(browse?.signals.openedActivity, false)
        XCTAssertEqual(browse?.signals.progressBars, 0)
        let opening = try await PortalPageReader.scan(page, domain: "americanexpress.com", openActivity: true)
        XCTAssertEqual(opening?.signals.openedActivity, true)
        let result = try await PortalPageReader.scan(page, domain: "americanexpress.com", openActivity: true)
        let tiles = try XCTUnwrap(result)
        XCTAssertFalse(tiles.signals.openedActivity)
        XCTAssertEqual(tiles.signals.progressBars, 2)
        XCTAssertTrue(tiles.headers.contains("••12345"))
        XCTAssertEqual(tiles.signals.creditRows, 1)
        XCTAssertEqual(tiles.blocks, ["$240 Sample Credit\nEarned this Year: $77.11 $15 Earned Oct - Dec $45 To Go Get up to $60 back quarterly."])
    }

    func testAmexActivityGuards() async throws {
        let page = WebPage()
        let url = try XCTUnwrap(URL(string: "https://global.americanexpress.com/card-benefits/view-all"))
        let browse = "<button>Browse Benefits</button>"
        let tab = "<button>View Benefits Activity</button>"
        for unsafe in [tab + tab, "<form>\(tab)</form>", "<a href='/activate'>View Benefits Activity</a>",
                       "<a href='#/activate'>View Benefits Activity</a>",
                       "<button disabled>View Benefits Activity</button>", "<button>Enroll</button>"] {
            for try await _ in page.load(simulatedRequest: URLRequest(url: url), responseHTML: browse + unsafe) {}
            let result = try await PortalPageReader.scan(page, domain: "americanexpress.com", openActivity: true)
            XCTAssertEqual(result?.signals.openedActivity, false)
        }
        let login = browse + tab + "<input type=password>"
        for try await _ in page.load(simulatedRequest: URLRequest(url: url), responseHTML: login) {}
        let result = try await PortalPageReader.scan(page, domain: "americanexpress.com", openActivity: true)
        XCTAssertNil(result)
    }

    func testAmexJoinedLabelsAndAccessibleMeters() async throws {
        let page = WebPage()
        let url = try XCTUnwrap(URL(string: "https://global.americanexpress.com/card-benefits/view-all"))
        let html = """
        <section><h3>$120 Example Credit</h3>
            <div>Earned<span>this</span>Year:$35</div>
            <progress></progress><span>$3</span><span>Earned</span>Dec<span>$7</span>ToGo</section>
        <section><h3>$200 Travel Credit</h3>
            <div role="progressbar" aria-valuetext="$35 of $200 used this year"></div></section>
        """
        for try await _ in page.load(simulatedRequest: URLRequest(url: url), responseHTML: html) {}
        let result = try await PortalPageReader.scan(page, domain: "americanexpress.com")
        let tiles = try XCTUnwrap(result)
        XCTAssertEqual(tiles.signals.creditRows, 1)
        XCTAssertEqual(Set(tiles.blocks), ["$120 Example Credit\nEarnedthisYear:$35 $3EarnedDec$7ToGo",
                                            "$200 Travel Credit\n$35 of $200 used this year"])
    }
}
