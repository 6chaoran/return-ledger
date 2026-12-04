# Return Ledger

Return Ledger is a personal iOS investment tracker written in SwiftUI. It records deposits and withdrawals by platform, tracks portfolio snapshots, and shows simple, time-weighted, and money-weighted returns in SGD, USD, or CNY.

## Build an IPA

In GitHub, go to **Actions → Build iOS IPA → Run workflow**. After the run succeeds, download **ReturnLedger-IPA** from the run summary and extract `ReturnLedger.ipa` from the ZIP. The bundle is ad hoc signed for packaging. Your sideloading tool supplies the device signing.

For a local build on a Mac with Xcode and the iOS SDK selected, run:

```bash
mkdir -p dist
Scripts/build-ipa.sh dist/ReturnLedger.ipa
```

The hosted workflow uses Xcode 26.5 on macOS. The app targets iOS 17 or later and uses the bundle identifier `com.returnledger.personal`. Keep that identifier when building an update for existing installs.

## Development handoff

- `Sources/Portfolio.swift` contains the data model and return calculations. Time-weighted returns without transaction-day valuations are estimates.
- `Sources/ExchangeRateService.swift` supplies dated ECB reference rates through Frankfurter. Transactions and snapshots retain their saved rates.
- The Google Sheets import accepts CSV and pasted cells. It supports the transaction headers Date, Invest, SGD in, and USD. It preserves both recorded amounts, maps IB to IBKR, and identifies re-imported rows. Import and reset live under Settings.
- `Sources/PortfolioStore.swift` and `Sources/PortfolioDocument.swift` manage on-device storage and an optional iCloud Drive document selected through Files. Reset clears the active portfolio and app-managed on-device copies.
- The 1.2 baseline passed local import, duplicate, reset, and coordinated file checks. Sideload installation and iCloud sync remain to be tested on a physical iPhone. Verify by opening a portfolio in Files, making a change, relaunching, and reopening the same file on a second device signed in to iCloud.
