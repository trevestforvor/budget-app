# Card benefits

The 0.7.3 iPhone importer works with the 0.7.1 server. The built-in demo also works without a server.

## Import a card

1. Open **Settings → Card benefits → Import benefits and offers** and choose a linked credit card.
2. If the app recognizes the issuer, sign in on its website and select one card.
3. For Amex statement credits, tap **Find Amex credits**. For other banks, tap **Sync offers and benefits**. The search checks the current page and can open one recognized offers or benefits list. If the site needs you to choose a list, open it while the search runs. You can tap **Stop looking** at any time.
4. Check the destination card, amounts and enrollment in **Review import**. Turn off items you want to skip. Choose a reset schedule if the bank left it unclear.
5. Tap **Save**. You can visit another page or card from the same bank and sync again in the same session. Tap **Done** to close it.

If the search finds only a preview, open the full list and sync again. Scroll or expand any sections the site loads on demand. The search stops after 18 seconds and explains what to try next. **Back** returns to the previous bank page.

### American Express

Budget starts on the U.S. Benefits dashboard. Select the card there. **Find Amex credits** looks under **Explore Benefits → View Benefits Activity → Credit Earned**. If the site opens on **Browse Benefits**, Budget can select the activity tab for you. If necessary, tap the tab yourself near the top of the page. **Rewards Activity** shows points. Use **Scan page** to check the current page, including a separate Amex Offers list that you open yourself. The bottom controls hide while the keyboard is open.

The review shows the amount left in the current period. For example, a quarterly tracker with $15 earned and $45 to go has a $60 limit for the quarter. A headline annual amount and a year-to-date total can be different. Budget skips spending thresholds, month ranges outside the current cycle and trackers without enough information to calculate a limit. If the review flags skipped credits, check the missing items on the bank page and add them manually if needed. Check the reset schedule and enrollment before saving.

The app has website entry points for American Express, Bank of America, Capital One, Chase, Citi, U.S. Bank and Wells Fargo. Website layouts, sign-in challenges and embedded-browser restrictions vary. These are starting links, with a shared reader for common English-language USD credit meters, spend offers and percentage offers. A website entry does not guarantee all the bank’s pages can be read.

**Paste details instead** works with any issuer, including the demo. Enter one perk or merchant per block, with a blank line between blocks. Try these fictional examples in the demo.

~~~
City Bike Credit
$5 of $20 used this month

Neighborhood Books
Spend $40, get $10 back
Expires 12/31/2027
Added to card
~~~

Paste only offer details. Leave out passwords, login codes, card numbers and personal details. When a site uses an unsupported format, choose **Set up manually** or use the card menu to add a benefit or offer.

## What gets saved

- The iPhone opens a temporary WebKit session restricted to the selected issuer’s HTTPS domain. The reader starts only when you request a scan. It skips visible password and one-time-code screens and checks rendered items, including open web components and same-origin frames. It can follow a recognized list link on the same origin or select the Amex activity tab described above. It never submits forms, signs in for you or activates offers. Activate offers at the bank and scan again to update their status.
- Before saving, the phone filters candidate details locally. The server receives the selected card ID, issuer, optional product name and last four or five digits, scan time, and selected benefit and offer fields. It receives no sign-in credentials, cookies, page HTML or browsing history. It checks the account and filters the fields again.
- A unique suffix match within the same issuer can select a different card for review. A conflicting or ambiguous suffix stops the scan. With no suffix, check the destination yourself. If the card is missing, link it under Accounts first.
- Imported benefits update by key or exact normalized name on that card. Refreshing a meter replaces the reading for that cycle. Earlier cycles stay available for the year’s total. A manual mark overrides the current cycle until cleared. The app compares statement credits with the meter without adding them together.
- A recent billed fee can suggest an amount and anniversary. A fee or a single purchase never selects a product. Starter templates are optional examples. Check their terms against the issuer’s current terms. Copies of custom profiles start without the original card’s enrollments, readings or redemption marks.
- Renewals, available credit and alerts depend on your saved amounts and reset dates. Check **Card settings & fee** for anniversary-based benefits. The reader doesn’t import points balances or earning-rate tables.

## Development

The parser and ledger share tests in CardBenefitsTests. PortalPageReaderTests uses simulated WebKit responses. SettingsUITests.testSyncFromBankDashboard exercises the search, cancellation, delayed offers and saving against an offline demo site. SettingsUITests.testReviewAmexActivity covers the Amex tab, partial results and a save to the demo ledger. SettingsUITests.testPortalKeyboardHidesControls checks that the controls return after dismissing the keyboard. SettingsUITests.testReviewCardImport covers the paste flow. Use synthetic data for fixtures and screenshots.
