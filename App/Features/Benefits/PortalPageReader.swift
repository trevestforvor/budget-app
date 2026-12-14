import Foundation
import WebKit

/// The bank page only supplies short candidate tiles to the local parser.
enum PortalPageReader {
    struct Tiles: Decodable {
        let headers: [String]
        let blocks: [String]
    }

    @MainActor
    static func scan(_ page: WebPage, domain: String) async throws -> Tiles? {
        let result = try await page.callJavaScript(readTiles, arguments: ["domain": domain], contentWorld: .defaultClient)
        guard let json = result as? String else { return nil }
        return try JSONDecoder().decode(Tiles.self, from: Data(json.utf8))
    }

    // Read only rendered tiles, in an isolated content world. No document-wide text,
    // form fields, cookies, network requests, automatic clicks, or page-provided code.
    private static let readTiles = #"""
    if (location.protocol !== 'https:' || (location.hostname !== domain &&
        !location.hostname.endsWith('.' + domain)) || location.port) return null;
    const visible = el => el.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}) &&
        !el.closest('[hidden], [aria-hidden="true"], form, [contenteditable="true"]');
    if ([...document.querySelectorAll('input[type=password], input[autocomplete=one-time-code]')]
        .some(el => el.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}))) return null;
    const headers = [...document.querySelectorAll('h1, h2, [aria-selected=true], [class*="selected-card"], [data-testid*="card-selector"]')]
        .filter(visible).map(el => (el.innerText || '').trim()).filter(t => t.length <= 120 && /\d{4,5}\b/.test(t)).slice(0,20);
    const selector = 'article, section, li, [role=listitem], [class*="benefit" i], [class*="offer" i], [data-testid*="benefit" i], [data-testid*="offer" i]';
    const candidates = new Map();
    for (const el of document.querySelectorAll(selector)) {
        if (!visible(el) || el.querySelector('form, input, textarea, select, [contenteditable=true]')) continue;
        let text = (el.innerText || '').trim();
        // Some rendered meters expose the dollar reading only through accessibility text.
        // Never treat a bare percentage or an unlabeled progress value as money.
        const meter = el.querySelector('progress, meter, [role=progressbar], [role=meter]');
        if (meter && visible(meter) && !text.includes('$')) {
            const value = meter.getAttribute('aria-valuetext') || '';
            if (value.length <= 100 && value.includes('$')) text += '\n' + value;
        }
        if (text.length > 600 || !/[$%]/.test(text) || !/\n/.test(text)) continue;
        if (!/[a-z]/i.test(text.split('\n')[0]) || !/[$%]/.test(text.slice(text.indexOf('\n')))) continue;
        if (el.querySelectorAll('h1,h2,h3,h4,[role=heading]').length > 1) continue;
        candidates.set(el, text);
        if (candidates.size >= 600) break;
    }
    // Drop wrappers around one or more tiles. A section heading is not a merchant.
    const wrappers = new Set();
    for (const el of candidates.keys()) {
        for (let parent = el.parentElement; parent; parent = parent.parentElement) {
            if (candidates.has(parent)) wrappers.add(parent);
        }
    }
    const blocks = [...candidates].filter(([el]) => !wrappers.has(el)).map(([,text]) => text);
    return JSON.stringify({headers, blocks});
    """#
}
