#if DEBUG && targetEnvironment(simulator)
import WebKit

/// Only the simulator's demo ledger can use this offline browser fixture.
enum PortalDemo {
    static var isEnabled: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-demo") && args.contains("-demoPortal")
    }

    @MainActor
    static func load(_ page: WebPage) {
        guard let url = URL(string: "https://bank.example/dashboard") else { return }
        page.load(simulatedRequest: URLRequest(url: url), responseHTML: """
        <meta name="viewport" content="width=device-width">
        <h1>Demo bank</h1>
        <main>
            <button type="button" aria-label="Neighborhood Books, 15% back">Details</button>
            <a href="#/offers">See all offers</a>
        </main>
        <script>
        window.onhashchange = () => {
            if (location.hash !== '#/offers') return;
            const main = document.querySelector('main');
            main.innerHTML = '<h2>Loading offers</h2>';
            setTimeout(() => {
                main.innerHTML = '<article><h3>City Bike Credit</h3>$5 of $20 used this month</article>' +
                    '<button type="button" aria-label="Neighborhood Books, 15% back">Details</button>';
            }, 1100);
        };
        </script>
        """)
    }
}
#endif
