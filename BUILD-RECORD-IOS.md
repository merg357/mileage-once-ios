# mileage-once-ios — iOS Build Record

Stage: BUILDING (advanced from NOT STARTED on 2026-12-08, ios-port-push-daily; scaffold by port lane, GitHub/CI completion by parent run).

## 2026-12-08
- Android source verified: ~/workspace/google-play-apps/mileage-tracker/ is package com.mergifystudios.mileageonce; latest shipped core v1.1 (vc3) in v11/app-src/ (Publisher API verified SERVING 2026-12-06). www/ = v11/app-src/assets/index.html.
- Pricing: FREE + $0.99 pro_unlock IAP (BUILD-RECORD monetization, listing-text.md header, FILING-PACKET — product ACTIVE at $0.99).
- Capacitor 7 + SPM project, iPhone, deployment target iOS 15.0, version 1.1 (3). ViewController.swift added per the Medic pattern; all Swift files registered in pbxproj.
- Native bridge: MileageBridgePlugin.swift + TripTracker.swift + StoreKitManager.swift — BillingBridge via StoreKit 2 `pro_unlock`; AndroidBridge saveTextFile/saveBlob/savePdfReport (native PDF renderer + share sheet); TrackBridge via CoreLocation mirroring TrackingService.java segmentation (2 fixes ≥2.0 m/s start, 90 s stop, 60 m accuracy reject, >70 m/s jump rule, 0.15 mi minimum, pending-trips + ack, one-shot location, work-reminder via UNUserNotificationCenter).
- iOS cuts (iOS copy only): promo-code entry fully REMOVED (sheet HTML, PROMO_SALT/HASHES, sha256Hex/applyPromo, More item + listener, Pro-card promo branch, renderPromoSheet, backup/erase promo-preservation spans; inert S.promo pinned null); "Google Play" → "App Store" (0 remain). Both JS blocks pass `node --check`.
- Location/privacy: Info.plist carries NSLocationWhenInUseUsageDescription + NSLocationAlwaysAndWhenInUseUsageDescription (on-device only wording) and UIBackgroundModes: location. App Privacy will NOT be "Data Not Collected" — precise location, App Functionality, never transmitted/shared (declaration drafted in appstore/listing.md).
- Icons: real 1024 from Play icon-512 + 2 hue-variant alternates baked (CFBundleAlternateIcons) + branded splash.
- Bundle ID com.mergifystudios.mileageonce (T97C5KSN73). Profile "Mileage Once App Store" c7859756-b54b-4bf8-b54f-d22ed881b3cb (ACTIVE).
- GitHub repo merg357/mileage-once-ios created + pushed; 7 CI secrets set; compile-proof CI SUCCESS — run 48073392107.
- Next: ASC app record → IAP product → signed build → TestFlight → listing pack → submit.
