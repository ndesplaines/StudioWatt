# Contributing to StudioWatt
Thanks for helping. Issues and pull requests are welcome, especially:
- utility rate providers,
- `--diagnose` reports from Mac models other than the Mac Studio (M5 Max).

## Ground rules
- No root and no private frameworks that require entitlements. Everything must run as a normal user.
- Keep the app buildable with the **Command Line Tools only**: `./scripts/build.sh` and `./scripts/test.sh` must pass.
- Put pure logic in testable types. For example, `RateCalculator` takes a `RateConfig` and a `Calendar`, so tests don't touch `UserDefaults`. Add self-tests to `Tests/main.swift`.
- Network access is limited to fetching a public rate page for the provider the user selected.

## Reporting hardware support
Run the following and paste the output into an issue. The serial number is omitted.
```bash
~/Applications/StudioWatt.app/Contents/MacOS/StudioWatt --diagnose
```

## Adding a utility provider
1. **Create the file.** Add `Sources/Providers/<YourUtility>.swift` with a struct conforming to `UtilityRateProvider` (declared in `Sources/RateEngine.swift`):
   ```swift
   struct ExampleUtilityProvider: UtilityRateProvider {
       let id = "example-utility"                        // stable, used in prefs + cache file names
       let displayName = "Example Utility – Residential (US-XX)"
       let shortName = "Example"
       let sourceURL = URL(string: "https://example.com/rates")!
       let published: [RatePeriod] = [                   // official fallback, cite the tariff
           RatePeriod(startDay: "2026-01-01", endDay: "2026-12-31", supplyPerKWh: 0.1500),
       ]
       func season(for date: Date, calendar: Calendar) -> Season {
           (6...9).contains(calendar.component(.month, from: date)) ? .summer : .winter
       }
       func parse(html: String, today: Date, calendar: Calendar) -> RatePeriod? {
           // Use Scrape.firstMatch(_:in:) and sanity-check the value range.
           nil
       }
   }
   ```
2. **Register it.** Add an instance to `UtilityProviders.all` in `Sources/RateEngine.swift`; it then appears in Settings automatically.
3. **Add a fixture.** Save a trimmed HTML fixture to `Tests/Fixtures/` and add parser tests to `Tests/main.swift`.
4. **Document it.** Cite the official rate source in a comment, and add a row to the provider table in `README.md`.

Prefer official sources: utility, regulator, or government sites. Rate pages behind bot challenges (e.g. Cloudflare) cannot be fetched with `URLSession`. Use the published fallback table instead.

## Pull requests
- Run `./scripts/test.sh` before opening a PR. CI runs the same tests plus a universal build.
- Keep UI changes consistent with macOS conventions: system fonts, SF Symbols, and the Liquid Glass surface.
