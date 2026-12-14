#if DEBUG && targetEnvironment(simulator)
import BudgetKit
import WebKit

/// Only the simulator's demo ledger can use this offline browser fixture.
enum PortalDemo {
    static var isEnabled: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-demo") && args.contains("-demoPortal")
    }

    static var issuer: CardIssuerPortal {
        if ProcessInfo.processInfo.arguments.contains("-demoActivity"), let amex = CardIssuerPortal.find("Amex") {
            return amex
        }
        return .simulated
    }

    @MainActor
    static func load(_ page: WebPage) {
        if let dashboard = issuer.benefitsDashboard {
            page.load(simulatedRequest: URLRequest(url: dashboard), responseHTML: """
            <meta name="viewport" content="width=device-width">
            <button>Browse Benefits</button>
            <button type="button" onclick="document.querySelector('main').hidden=false">View Benefits Activity</button>
            <main hidden>
                <h2>Credit Earned</h2>
                <section><h3>$240 Sample Credit</h3><div>Earned this Year: $77.11</div>
                    <progress></progress>$15 Earned Jul - Sep $45 To Go</section>
                <section><h3>Membership Credit</h3>
                    <progress></progress>$12 Earned Sep <p>Get $10 back plus applicable taxes.</p></section>
                <article><h3>Bookshop</h3>15% back</article>
            </main>
            """)
            return
        }
        guard let url = URL(string: "https://bank.example/dashboard") else { return }
        page.load(simulatedRequest: URLRequest(url: url), responseHTML: """
        <meta name="viewport" content="width=device-width">
        <h1>Demo bank</h1>
        <input type="text" aria-label="Demo search" style="font-size: 18px">
        <button type="button" onclick="document.querySelector('input').blur()">Dismiss search</button>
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
