import Foundation
import WebKit

/// Collect short rendered tiles and, optionally, one same-origin list destination.
/// Only the parsed and reviewed terms can leave the device.
enum PortalPageReader {
    struct Signals: Decodable {
        let rewardsActivity: Bool
        let benefits: Bool
        let progressBars: Int
        let activityTab: Bool
        let openedActivity: Bool
        let creditRows: Int
    }

    struct Tiles: Decodable {
        let signals: Signals
        let headers: [String]
        let blocks: [String]
        let listURL: URL?
        let listLabel: String?
        let expandsOffers: Bool

        // Unrelated progress spinners can change while the card details stay stable.
        func hasSameContent(as other: Self?) -> Bool {
            guard let other else { return false }
            return headers == other.headers && blocks == other.blocks && listURL == other.listURL
                && listLabel == other.listLabel && expandsOffers == other.expandsOffers
        }
    }

    @MainActor
    static func scan(_ page: WebPage, domain: String, findList: Bool = false,
                     openActivity: Bool = false) async throws -> Tiles? {
        let result = try await page.callJavaScript(readTiles, arguments: ["domain": domain, "findList": findList,
                                                   "openActivity": openActivity],
                                                   contentWorld: .defaultClient)
        guard let json = result as? String else { return nil }
        return try JSONDecoder().decode(Tiles.self, from: Data(json.utf8))
    }

    // Isolated world. No form values, cookies or network interception. Skip
    // sign-in screens before inspecting any tiles, including in open
    // web components and same-origin frames. Never cross a frame origin boundary.
    private static let readTiles = #"""
    if (location.protocol !== 'https:' || (location.hostname !== domain &&
        !location.hostname.endsWith('.' + domain)) || location.port || location.username || location.password) return null;
    const rendered = el => el.checkVisibility({checkOpacity:true, checkVisibilityCSS:true});
    const visible = el => rendered(el) &&
        !el.closest('[hidden], [aria-hidden="true"], form, [contenteditable="true"]');
    const roots = [document];
    for (const root of roots) {
        if ([...root.querySelectorAll('input[type=password], input[autocomplete~="one-time-code"], input[autocomplete~="username"]')]
            .some(rendered)) return null;
        for (const el of root.querySelectorAll('*')) {
            if (roots.length >= 40) break;
            if (el.shadowRoot && visible(el)) roots.push(el.shadowRoot);
            if (el.localName === 'iframe' && visible(el)) {
                if (el.contentDocument && el.contentDocument.location.origin === location.origin) roots.push(el.contentDocument);
            }
        }
    }
    const query = selector => roots.flatMap(root => [...root.querySelectorAll(selector)]);
    const plain = s => (s || '').replace(/\s+/g,' ').trim();
    const headingSelector = 'h1,h2,h3,h4,h5,h6,[role=heading]';
    const headings = query(headingSelector).filter(visible).map(el => plain(el.innerText));
    const meterSelector = 'progress,meter,[role=progressbar],[role=meter]';
    const meters = query(meterSelector).filter(visible);
    const amex = location.hostname === 'global.americanexpress.com' && /^\/card-benefits(\/|$)/.test(location.pathname);
    const tabs = amex ? [...document.querySelectorAll('button,[role=tab],a,[role=button]')]
        .filter(el => visible(el) && !el.closest('form,[disabled],[aria-disabled=true]')) : [];
    const activity = tabs.filter(el => plain(el.innerText) === 'View Benefits Activity');
    const signals = {
        rewardsActivity: headings.some(t => /^(?:view all )?rewards activity$/i.test(t)),
        benefits: /^\/card-benefits(\/|$)/.test(location.pathname) ||
            headings.some(t => /^(?:all |card |your )?benefits?(?: activity| dashboard)?$/i.test(t)),
        progressBars: meters.length,
        activityTab: activity.length > 0, openedActivity: false,
        creditRows: 0
    };
    const headers = query('h1,h2,h3,[aria-selected=true],[class*="selected-card" i],[data-testid*="card-selector" i]')
        .filter(visible).map(el => plain(el.innerText || el.getAttribute('aria-label')))
        .filter(t => t.length <= 120 && /\d{4,5}\b/.test(t)).slice(0,20);
    if (amex) {
        for (const el of query('button,[role=button],[aria-haspopup],[role=combobox]')) {
            if (!visible(el)) continue;
            const suffix = plain(el.innerText).match(/^•\s*(\d{5})$/);
            if (suffix) headers.unshift('••' + suffix[1]);
        }
    }
    // Explicit Find Amex credits action only. The default tab is Browse Benefits.
    // Never operate a form, enrollment, offer or generic "View all" control.
    if (openActivity && amex && activity.length === 1 && !meters.length &&
        tabs.some(el => plain(el.innerText) === 'Browse Benefits')) {
        const tab = activity[0];
        const link = tab.closest('a');
        const safeLink = !link || (link.origin === location.origin && link.pathname === location.pathname &&
            link.search === location.search && !link.username && !link.password &&
            /^(?:#(?:(?:view-)?benefits-)?activity)?$/i.test(link.hash) && !link.hasAttribute('download'));
        if (safeLink && !tab.form && !tab.closest('[aria-selected=true],[aria-current=page]') &&
            !tab.querySelector('form,input,button,a')) {
            tab.click();
            signals.openedActivity = true;
            return JSON.stringify({headers, blocks: [], listURL: null, listLabel: null, expandsOffers: false, signals});
        }
    }

    // Only offer-list anchors with a literal, read-only route are candidates.
    // SPA controls without a safe URL need the user to open the list themselves.
    const destinations = new Set();
    let listLabel = null;
    let expandsOffers = false;
    if (findList) {
        for (const el of query('a,button,[role=link],[role=button]')) {
            if (!visible(el) || el.closest('[disabled],[aria-disabled=true],[download]')) continue;
            const label = plain(el.innerText || el.getAttribute('aria-label'));
            const section = el.closest('section,article,[role=region]');
            const heading = plain(section?.querySelector('h1,h2,h3,[role=heading]')?.innerText);
            const all = /^(view|see|show) all$/i.test(label) && /^(amex offers( & benefits)?|chase offers|card offers|merchant offers)$/i.test(heading);
            if (!all && !/^(?:(?:view|see|show)(?: all)? )?(?:(?:amex|chase|merchant|card|citi merchant|capital one) offers(?: & benefits)?|offers|bankamerideals|wells fargo deals|u\.?s\.? bank deals|card benefits|benefits dashboard)(?: \(\d+\))?$/i.test(label)) continue;
            const fullList = all || /^(view|see|show) all\b.*offers/i.test(label);
            if (!listLabel || fullList) listLabel = label;
            if (el.localName !== 'a' || !el.getAttribute('href') || el.getAttribute('href') === '#') continue;
            let url;
            try { url = new URL(el.href); } catch { continue; }
            if (url.origin !== location.origin || url.username || url.password || url.search ||
                url.href === location.href || url.href.length > 260) continue;
            const route = (url.pathname + url.hash).toLowerCase();
            const path = route.replace('/#/', '/').replace('#/', '/').replace('/#', '/');
            if (!/^\/(?:(?:en-us|us|account|accounts|customer|secure|online|dashboard|cards|card|rewards|benefits|home|web|app)\/){0,6}(?:(?:amex-|chase-|merchant-|card-)?offers(?:-and-benefits)?|bankamerideals|deals|card-benefits|benefits-dashboard)(?:\/(?:all|list|available))?\/?$/.test(path)) continue;
            destinations.add(url.href);
            if (fullList) expandsOffers = true;
        }
    }
    const listURL = destinations.size === 1 ? [...destinations][0] : null;

    const selector = 'article,section,li,[role=listitem],[role=group],button,a[href],[role=button],' +
        '[class*="benefit" i],[class*="offer" i],[class*="deal" i],[class*="reward" i],[class*="tile" i],' +
        '[data-testid*="benefit" i],[data-testid*="offer" i],[data-testid*="deal" i],[data-testid*="reward" i]';
    const candidates = new Map();
    const elements = new Set(query(selector));
    for (const label of query(headingSelector + ',' + meterSelector)) {
        // A bar and its label can live in adjacent nested containers.
        let parent = label.parentElement;
        for (let depth = 0; parent?.localName === 'div' && depth < 3; depth++, parent = parent.parentElement) {
            elements.add(parent);
        }
    }
    for (const el of elements) {
        if (!visible(el) || el.querySelector('form,input,textarea,select,[contenteditable=true]')) continue;
        const headings = el.querySelectorAll(headingSelector);
        if (headings.length > 1) continue;
        let text = (el.innerText || '').trim();
        if (text.length > 600) continue;
        const meter = el.querySelector(meterSelector);
        if (meter && visible(meter)) {
            const value = plain(meter.getAttribute('aria-valuetext'));
            const heading = plain(headings[0]?.innerText);
            const body = heading && text.startsWith(heading) ? text.slice(heading.length) : text;
            if (value.length <= 100 && value.includes('$') && !body.includes('$')) text += '\n' + value;
        }
        const aria = plain(el.getAttribute('aria-label'));
        if (!/[$%]/.test(text) && /[$%]/.test(aria) && aria.length <= 250) text = aria;
        if (!/[$%]/.test(text)) continue;
        // Inline spans, a logo instead of a heading, and single accessible labels
        // are common on mobile. Keep the title separate from the reward terms.
        const image = el.querySelector('img[alt]');
        const title = plain(headings[0] && visible(headings[0]) ? headings[0].innerText :
            image && visible(image) ? image.alt.replace(/\s+logo$/i, '') : '');
        if (title && title.length <= 80 && /[a-z]/i.test(title) && !/^(?:logo|offer|deals?|benefits?)$/i.test(title)) {
            if (text.startsWith(title)) text = title + '\n' + text.slice(title.length).trim();
            else if (/^(?:[$\d]|spend\b|get\b|earn\b|save\b|receive\b)/i.test(text)) text = title + '\n' + text;
        }
        if (!text.includes('\n')) {
            text = text.replace(/^([^$%\n]{2,80}?)(?:\s*[,|:–—-]\s*|\s+)(?=(?:spend|get|earn|save|receive)\s+[$\d]|\$\d|\d{1,3}%)/i, '$1\n');
        }
        if (text.length > 600 || !text.includes('\n') || !/[a-z]/i.test(text.split('\n')[0]) ||
            /^(?:get|earn|save|receive|spend|spend at least|up to|expires?|add to card)$/i.test(text.split('\n')[0].trim()) ||
            !/[$%]/.test(text.slice(text.indexOf('\n')))) continue;
        candidates.set(el, text);
        if (candidates.size >= 600) break;
    }
    const wrappers = new Set();
    for (const el of candidates.keys()) {
        for (let parent = el.parentElement; parent; parent = parent.parentElement) {
            if (candidates.has(parent)) wrappers.add(parent);
        }
    }
    // Anchor each Amex tracker to the nearest container with one bar and one
    // credit title. Generic tile selectors can otherwise pick the nested caption
    // or the spend tracker immediately above Credit Earned.
    const creditRows = new Set();
    const extracted = new Set();
    if (amex) {
        for (const meter of meters) {
            let el = meter.parentElement;
            for (let depth = 0; el && depth < 10; depth++, el = el.parentElement) {
                if (el === document.body || el.querySelectorAll(meterSelector).length !== 1 ||
                    el.querySelector('form,input,textarea,select,[contenteditable=true]')) break;
                const text = (el.innerText || '').trim();
                if (text.length > 1400) break;
                const match = text.match(/^([^\n]{1,85}?\bCredit)[‡®*]?\s*(?=(?:Earned\s*this\s*Year|\$))/i);
                if (!match || !/\$\s*[\d,.]+\s*(?:earned|received)/i.test(text)) continue;
                const body = plain(text.slice(match[0].length));
                creditRows.add(plain(match[1]) + '\n' + body.slice(0,480));
                extracted.add(meter);
                break;
            }
        }
    }
    signals.creditRows = creditRows.size;
    const blocks = [...creditRows, ...[...candidates].filter(([el, text]) => {
        if (wrappers.has(el)) return false;
        const meter = amex && el.querySelector(meterSelector);
        return !meter || (!extracted.has(meter) && /\bcredits?\b/i.test(text.split('\n')[0]));
    }).map(([,text]) => text)];
    return JSON.stringify({headers, blocks, listURL, listLabel, expandsOffers, signals});
    """#
}
