# Mileage Once: Mileage Log — App Store Connect listing pack (PREPARED, not submitted)

Copy mirrors the live Google Play listing for the same app (sources:
`/home/hatch/workspace/google-play-apps/mileage-tracker/release/listing/listing-text.md`
and the ASO send recorded 2026-12-06 in
`/home/hatch/workspace/google-play-apps/mileage-tracker/BUILD-RECORD.md`),
with store wording adapted for the App Store. The shipped core is
Android v1.1 (vc3), live on Play since 2026-11-24 / verified SERVING
2026-12-06 — the description below adds its favorite places/routes and
Work Week Planner features to the filed v1.0 copy.

## Identity
- **Name:** `Mileage Once: Mileage Log` (25)
- **Subtitle:** `Mileage log & tracker for taxes` (31 — trim to `Mileage log & tax tracker` (25) if ASC counts 31 over the 30 limit at entry; verify at submission)
- **Bundle ID:** com.mergifystudios.mileageonce
- **SKU:** mileage-once-ios
- **Categories:** Finance / Productivity
- **Price:** Free app + one $0.99 non-consumable IAP `pro_unlock` (StoreKit product submitted with the version; paywall screenshot in the review pack). No subscriptions.
- **Age rating:** expected 4+ (questionnaire at submission; no objectionable content).

## Promotional text (170 chars)
Mileage log, no subscription. Arm, drive, classify — $0.99 once, forever. GPS trips, one-tap classification, PDF tax report and CSV. Your miles never leave your phone.

## Description
Do the math on your mileage app. $13.99 a month is $168 a year — every year, forever — to write down how far you drove. It was $5.99 not long ago. It keeps going up.

Mileage Once costs $0.99. Once. That's the whole business model: you pay for the app, the app works for you, and nobody bills you again in February.

HOW IT WORKS
Tap ARM before you drive. While armed, Mileage Once watches for movement and logs each drive as its own trip — start, end, and miles off the GPS track. When you park, the trip waits in a classify box: one tap for Business, one for Personal. Anything it missed, add by hand in seconds — type the miles, or enter odometer start and end and it does the subtraction.

FAVORITES & YOUR WORK WEEK (v1.1)
Save favorite places and favorite routes — your regular drives log in one tap. Set up the Work Week Planner (fixed weekdays or a rotating shift cycle) and the home screen shows your week, the commute miles to expect, and plan vs. actual in Stats.

YOUR MILES NEVER LEAVE YOUR PHONE
A mileage log knows where you live, where you work, and which clients you visit. The subscription trackers keep that map on their servers. Mileage Once can't: there is no account, no cloud, no ads, no analytics. Your drives live on your device, in a log you can back up, export, or erase — and that's the end of the story.

AT TAX TIME
Export a clean PDF report with totals by category and the deduction math done at your rates — or a CSV for your spreadsheet. Mileage rates are pre-filled with the current IRS standard mileage rates as a reference and are yours to edit; verify the current rate at irs.gov. Mileage Once keeps records — it is not tax advice.

FREE VS THE ONE-TIME UNLOCK
Free: armed GPS tracking, unlimited manual trips, one-tap classification, CSV export, one vehicle. No trial clock, no trip limits.
The $0.99 one-time unlock adds: the PDF tax report, multiple vehicles, custom categories and custom rates, and full stats. One payment, yours for good — no subscription, ever.

THE HONEST VERSION
Mileage Once does not detect drives while it's disarmed — you arm it when you want it watching, and a notification shows while it is. Your phone, your call.

For gig drivers, realtors, contractors, and anyone self-employed who is done renting a notebook.

Questions: jimmergenthaler@gmail.com

MORE FROM MERGIFY STUDIOS
• ShiftPay Check: Overtime Calc — overtime & paycheck checker for shift workers.
• POD Profit Calculator: Fees — true print-on-demand profit after Etsy & marketplace fees.
• KDP Print Toolkit: Spine Calc — KDP spine, cover size, print cost & royalty calculator.
• Massage SOAP Notes: Client Log — fast SOAP notes and client records for massage therapists.

## Keywords (100 chars)
mileage log,mileage tracker,irs,tax deduction,gig driver,trip log,odometer,csv,pdf report,expense

## URLs
- **Privacy Policy URL:** https://mergifystudios.com/mileageonce/privacy.html
- **Support URL:** https://mergifystudios.com/ (fleet site; app page where published)

## App Privacy label
NOT "Data Not Collected" — this app uses location. Declare:
- **Location → Precise Location** (and Approximate Location): collected
  = on-device only framing per the ASC questionnaire at submission —
  the truth to preserve: location is processed on the device to record
  trips the user armed; it is never transmitted off the device (no
  server exists), never shared, never used for tracking. Purpose:
  App Functionality. Linked to identity: No. Tracking: No.
- **Purchase history:** purchases are processed by the App Store; the
  app receives only the entitlement signal (Pro owned / not owned).
  Declare per ASC guidance for StoreKit IAP at submission.
- All other data types: none. No account, no ads, no analytics, no
  third-party SDKs that collect data.
- Location permission strings shipped in the binary:
  NSLocationWhenInUseUsageDescription +
  NSLocationAlwaysAndWhenInUseUsageDescription (armed tracking only),
  UIBackgroundModes = location.

## App Review Information
- **Sign-in required:** No.
- **Notes:** Tracking is user-armed: open the Track tab and tap ARM
  (grant location when asked), drive at least 0.15 mi, and the trip
  appears in Trips for one-tap classification. The Pro unlock is the
  $0.99 non-consumable `pro_unlock`; the paywall is in More → Pro card.
  See BUILD-RECORD-IOS.md for the bridge surface and the iOS cuts
  applied to the core.
