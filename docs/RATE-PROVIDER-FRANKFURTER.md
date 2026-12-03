# Exchange-rate provider: Frankfurter (BL-08b)

Status: adapter implemented behind `ExchangeRateProviding`. Checked live on 3 December 2026.
Decision basis: Stage 4 product call (Frankfurter behind a protocol, with a live licence and
availability check). Not an owner decision and not device-verified.

## What was checked, and where

| Check | Result | Source |
| --- | --- | --- |
| Cost, key, quota | Free, no key, no quotas or monthly caps. | https://frankfurter.dev/llms.txt |
| Software licence | MIT. | https://frankfurter.dev/license/ |
| Data terms | Frankfurter does not own the rates. The provider's own terms apply. Rates are "as is", can be late, missing or revised. Blended rates are Frankfurter's own calculation, not an official rate. | https://frankfurter.dev/license/ |
| ECB terms | Free reuse if the source is quoted (for example "Source: ECB statistics.") and the statistics are not modified. | https://www.ecb.europa.eu/stats/ecb_statistics/governance_and_quality_framework/html/usage_policy.en.html |
| ECB publication time | Reference rates are published around 16:00 CET on working days. | https://www.ecb.europa.eu/stats/policy_and_exchange_rates/euro_reference_exchange_rates/html/index.en.html |
| Availability | `GET https://api.frankfurter.dev/v2/providers/ecb/rates` returned 200 with 30 EUR-based quotes dated 2026-12-03. `GET https://api.frankfurter.dev/v2/rates?quotes=...` (blended) also returned 200. | live requests, 3 December 2026 |
| Response shape | A flat JSON array of `{date, base, quote, rate}`. The date is a calendar date, with no time. | https://api.frankfurter.dev/v2/openapi.json |

## Choices made in the adapter

1. Default route is the official ECB one (`/v2/providers/ecb/rates`), not the blended route, because
   the blended rate is Frankfurter's own calculation. The blended route is available as a
   scope and is labelled "not an official rate" in the provider field.
2. Only the euro base is requested. That matches the EUR pivot in `CurrencyConverter`.
3. Effective timestamp is the rate date at 00:00 UTC. The API gives no time, so this never makes a
   rate look newer than it is. Consequence: a cached rate is only eligible until 00:00 UTC on the
   day after its date (24 hours), so after a failed fresh retrieval the cache helps only on the
   same UTC day as the rate date. A fresh retrieval is always eligible whatever its date. If the
   owner wants a longer offline window, the 24-hour limit (AC-027) would need to change.
4. Attribution: wherever an ECB-sourced rate is shown, the screen must carry
   `RateAttribution.ecb` ("Source: ECB statistics."). Rates are stored exactly as published.
   The converted amounts are our own derived arithmetic, not a modification of the statistic.
5. Requests carry only currency codes. No account data, amounts, notes or identifiers are sent.

## Coverage (the main limitation)

- The ECB route returned 30 currencies on 3 December 2026. Of the 63 currencies offered in the
  currency picker, 28 have an ECB rate (AUD, BRL, CAD, CHF, CNY, CZK, DKK, EUR, GBP, HKD, HUF, IDR,
  ILS, INR, ISK, JPY, KRW, MXN, MYR, NOK, NZD, PHP, PLN, SEK, SGD, THB, TRY, USD, ZAR).
- The rest, including BWP, NAD, LSL, KES, NGN, AED, ZMW, MZN and GHS, get no ECB rate. Their amounts
  are excluded with the reason "no rate available" (AC-028 partial total).
- The blended route returned rates for all nine of those sampled on the same day (AED, BWP, GHS, KES,
  LSL, MZN, NAD, NGN, ZMW). Switching scope is a one-line change; it trades official status for
  coverage and needs a product decision.

## Not covered here

- Rate persistence beyond the in-memory cache seam (`RateCacheStoring`), and the completion
  snapshot (AC-030, AC-031), belong to a later batch.
- No live-network test runs in CI. Live availability was checked by hand on the date above and
  should be re-checked before release.
