import Foundation
import WebKit

/// Collect short rendered tiles and, optionally, one same-origin list destination.
/// Only the parsed and reviewed terms can leave the device.
enum PortalPageReader {
    struct Tiles: Decodable, Equatable {
        let headers: [String]
        let blocks: [String]
        let listURL: URL?
        let listLabel: String?
        let expandsOffers: Bool
    }

    @MainActor
    static func scan(_ page: WebPage, domain: String, findList: Bool = false) async throws -> Tiles? {
        let result = try await page.callJavaScript(readTiles, arguments: ["domain": domain, "findList": findList],
                                                   contentWorld: .defaultClient)
        guard let json = result as? String else { return nil }
        return try JSONDecoder().decode(Tiles.self, from: Data(json.utf8))
    }

    // Isolated world. No form values, cookies, network interception or synthetic
    // clicks. Skip sign-in screens before inspecting any tiles, including in open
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
            if (el.localName === 'iframe' && visible(el) && el.contentDocument &&
                el.contentDocument.location.origin === location.origin) roots.push(el.contentDocument);
        }
    }
    const query = selector => roots.flatMap(root => [...root.querySelectorAll(selector)]);
    const plain = s => (s || '').replace(/\s+/g,' ').trim();
    const headers = query('h1,h2,h3,[aria-selected=true],[class*="selected-card" i],[data-testid*="card-selector" i]')
        .filter(visible).map(el => plain(el.innerText || el.getAttribute('aria-label')))
        .filter(t => t.length <= 120 && /\d{4,5}\b/.test(t)).slice(0,20);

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
    const headingSelector = 'h1,h2,h3,h4,[role=heading]';
    const elements = new Set(query(selector));
    for (const label of query('h3,h4,[role=heading],[role=progressbar],meter,progress')) {
        const parent = label.parentElement;
        if (parent?.localName === 'div') elements.add(parent);
    }
    for (const el of elements) {
        if (!visible(el) || el.querySelector('form,input,textarea,select,[contenteditable=true]')) continue;
        const headings = el.querySelectorAll(headingSelector);
        if (headings.length > 1) continue;
        let text = (el.innerText || '').trim();
        if (text.length > 600) continue;
        const meter = el.querySelector('progress,meter,[role=progressbar],[role=meter]');
        if (meter && visible(meter)) {
            const value = plain(meter.getAttribute('aria-valuetext'));
            if (value.length <= 100 && value.includes('$') && !text.includes(value) &&
                !text.slice(text.indexOf('\n') + 1).includes('$')) text += '\n' + value;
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
    const blocks = [...candidates].filter(([el]) => !wrappers.has(el)).map(([,text]) => text);
    return JSON.stringify({headers, blocks, listURL, listLabel, expandsOffers});
    """#
}
