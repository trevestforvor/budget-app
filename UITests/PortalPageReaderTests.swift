import WebKit
import XCTest

/// Exercise real WebKit layout and isolated script execution with a local, simulated response.
@MainActor
final class PortalPageReaderTests: XCTestCase {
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
}
