import Foundation
import UIKit
import WebKit
import Capacitor

/// MileageBridgePlugin — iOS counterpart of the Android shell's native
/// surface for Mileage Once:
///  - `BillingBridge` (Play Billing) backed by StoreKit 2 `pro_unlock`
///    ($0.99 non-consumable), state pushed through `window.__onBilling`
///    in the Android shape {"owned","status","price","debug"}.
///  - `AndroidBridge` file export: saveTextFile / saveBlob /
///    savePdfReport (native PDF renderer mirroring the Android
///    PdfDocument layout; the page computes all figures and passes
///    display strings, exactly as on Android).
///  - `TrackBridge` armed GPS tracking backed by TripTracker
///    (CoreLocation), mirroring TrackingService.java's contract:
///    hasLocationPermission / requestLocationPermission /
///    notificationsGranted / requestNotificationPermission /
///    startTracking / stopTracking / getState / getPendingTrips /
///    ackTrip / requestOneShot / getLastLocation / setWorkReminder /
///    clearWorkReminder.
/// The Android bridges return values synchronously; Capacitor plugin
/// calls are async, so the document-start shim keeps native-pushed
/// caches (window.__trackState, window.__pendingTrips, window.__lastLoc,
/// window.__hasLocPerm, window.__notifGranted) and the synchronous JS
/// getters read those caches — the same pattern the fleet billing shim
/// uses with window.__prBillingState.
/// The core's promo-code entry is cut from the iOS copy (Jim's
/// 2026-12-02 ruling: promo-code entry never ships on iOS), so the
/// promo grant path has no writer on this platform.
@objc(MileageBridgePlugin)
public class MileageBridgePlugin: CAPPlugin, CAPBridgedPlugin {

    public let identifier = "MileageBridgePlugin"
    public let jsName = "MileageBridge"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "billingBuy", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "billingRestore", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "billingRefresh", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "saveTextFile", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "saveBlob", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "savePdfReport", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "trackRefresh", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "trackRequestLocPerm", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "trackRequestNotifPerm", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "trackStart", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "trackStop", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "trackAckTrip", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "trackOneShot", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "trackSetReminder", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "trackClearReminder", returnType: CAPPluginReturnPromise)
    ]

    private static let shimJS = #"""
(function(){
  if (window.BillingBridge) return;
  function plugin(){ return window.Capacitor && window.Capacitor.Plugins && window.Capacitor.Plugins.MileageBridge; }
  function callNative(name, opts){ var p = plugin(); if (p && p[name]) { try { var r = p[name](opts || {}); if (r && r.catch) r.catch(function(){}); } catch(e){} } }
  window.__prBillingState = '';
  window.__trackState = '{"armed":false,"inTrip":false,"tripMiles":0,"speedMph":null,"fixes":0,"rejected":0,"discarded":0}';
  window.__pendingTrips = '[]';
  window.__lastLoc = '{}';
  window.__hasLocPerm = false;
  window.__notifGranted = true;
  window.BillingBridge = {
    getState: function(){ callNative('billingRefresh', {}); return window.__prBillingState || ''; },
    refresh: function(){ callNative('billingRefresh', {}); },
    buy: function(){ callNative('billingBuy', {}); },
    restore: function(){ callNative('billingRestore', {}); }
  };
  window.AndroidBridge = {
    saveTextFile: function(name, content){ callNative('saveTextFile', {name: name || 'export.txt', content: content || ''}); },
    saveBlob: function(name, b64){ callNative('saveBlob', {name: name || 'export.bin', base64: b64 || ''}); },
    savePdfReport: function(name, json){ callNative('savePdfReport', {name: name || 'report.pdf', json: json || '{}'}); }
  };
  window.TrackBridge = {
    hasLocationPermission: function(){ callNative('trackRefresh', {}); return !!window.__hasLocPerm; },
    requestLocationPermission: function(){ callNative('trackRequestLocPerm', {}); },
    notificationsGranted: function(){ return !!window.__notifGranted; },
    requestNotificationPermission: function(){ callNative('trackRequestNotifPerm', {}); },
    startTracking: function(){ callNative('trackStart', {}); return window.__hasLocPerm ? 'ok' : 'no-permission'; },
    stopTracking: function(){ callNative('trackStop', {}); return 'ok'; },
    getState: function(){ return window.__trackState || '{}'; },
    getPendingTrips: function(){ return window.__pendingTrips || '[]'; },
    ackTrip: function(id){ try { var a = JSON.parse(window.__pendingTrips || '[]'); a = a.filter(function(t){ return t.id !== id; }); window.__pendingTrips = JSON.stringify(a); } catch(e){} callNative('trackAckTrip', {id: id || ''}); },
    requestOneShot: function(){ callNative('trackOneShot', {}); },
    getLastLocation: function(){ return window.__lastLoc || '{}'; },
    setWorkReminder: function(json){ callNative('trackSetReminder', {json: json || '{}'}); },
    clearWorkReminder: function(){ callNative('trackClearReminder', {}); }
  };
})();
"""#

    private let store = StoreKitManager()
    private var tracker: TripTracker?

    private func onMain<T>(_ work: () -> T) -> T {
        if Thread.isMainThread { return work() }
        var result: T!
        DispatchQueue.main.sync { result = work() }
        return result
    }

    private func trackerOnMain() -> TripTracker {
        return onMain {
            if let t = self.tracker { return t }
            let t = TripTracker()
            t.onChange = { [weak self] in self?.pushTrack() }
            self.tracker = t
            return t
        }
    }

    override public func load() {
        if let webView = bridge?.webView {
            webView.configuration.userContentController.addUserScript(
                WKUserScript(source: MileageBridgePlugin.shimJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        store.onState = { [weak self] json in self?.pushBilling(json) }
        store.onToast = { [weak self] msg in self?.toast(msg) }
        store.refresh()
        _ = trackerOnMain()
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        for delay in [1.0, 2.0, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                self.pushBilling(self.store.stateJSON())
                self.pushTrack()
            }
        }
    }

    @objc private func appDidBecomeActive() {
        store.refresh()
        pushTrack()
        eval("window.__onNativeResume&&window.__onNativeResume()")
    }

    private func eval(_ js: String) {
        DispatchQueue.main.async { [weak self] in
            self?.bridge?.webView?.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    private func jsStringLiteral(_ s: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [s]),
              let arr = String(data: data, encoding: .utf8),
              arr.count >= 2 else { return "\"\"" }
        return String(arr.dropFirst().dropLast())
    }

    private func pushBilling(_ json: String) {
        eval("window.__prBillingState=\(jsStringLiteral(json));window.__onBilling&&window.__onBilling(\(jsStringLiteral(json)))")
    }

    private func pushTrack() {
        let t = trackerOnMain()
        let js = "window.__trackState=\(jsStringLiteral(t.stateJSON()));"
            + "window.__pendingTrips=\(jsStringLiteral(t.pendingJSON()));"
            + "window.__lastLoc=\(jsStringLiteral(t.getLastLocationJSON()));"
            + "window.__hasLocPerm=\(t.hasPermission());"
            + "window.__notifGranted=\(t.notifGranted);"
        eval(js)
    }

    private func toast(_ msg: String) {
        eval("window.toast&&window.toast(\(jsStringLiteral(msg)))")
    }

    // ---------------- billing ----------------

    @objc func billingBuy(_ call: CAPPluginCall) { store.buy(); call.resolve() }
    @objc func billingRestore(_ call: CAPPluginCall) { store.restore(); call.resolve() }
    @objc func billingRefresh(_ call: CAPPluginCall) { store.refresh(); call.resolve() }

    // ---------------- tracking ----------------

    @objc func trackRefresh(_ call: CAPPluginCall) { pushTrack(); call.resolve() }
    @objc func trackRequestLocPerm(_ call: CAPPluginCall) {
        onMain { trackerOnMain().requestLocationPermission() }
        call.resolve()
    }
    @objc func trackRequestNotifPerm(_ call: CAPPluginCall) {
        trackerOnMain().requestNotificationPermission()
        call.resolve()
    }
    @objc func trackStart(_ call: CAPPluginCall) {
        _ = onMain { trackerOnMain().startTracking() }
        pushTrack()
        call.resolve()
    }
    @objc func trackStop(_ call: CAPPluginCall) {
        _ = onMain { trackerOnMain().stopTracking() }
        pushTrack()
        call.resolve()
    }
    @objc func trackAckTrip(_ call: CAPPluginCall) {
        let id = call.getString("id") ?? ""
        onMain { trackerOnMain().ackTrip(id: id) }
        pushTrack()
        call.resolve()
    }
    @objc func trackOneShot(_ call: CAPPluginCall) {
        onMain { trackerOnMain().requestOneShot() }
        call.resolve()
    }
    @objc func trackSetReminder(_ call: CAPPluginCall) {
        let json = call.getString("json") ?? "{}"
        trackerOnMain().setWorkReminder(json: json)
        call.resolve()
    }
    @objc func trackClearReminder(_ call: CAPPluginCall) {
        trackerOnMain().clearWorkReminder()
        call.resolve()
    }

    // ---------------- file export ----------------

    private func presentShare(items: [Any], _ call: CAPPluginCall) {
        DispatchQueue.main.async { [weak self] in
            guard let vc = self?.bridge?.viewController else { call.resolve(); return }
            let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
            if let pop = activity.popoverPresentationController {
                pop.sourceView = vc.view
                pop.sourceRect = CGRect(x: vc.view.bounds.midX, y: vc.view.bounds.midY, width: 0, height: 0)
            }
            vc.present(activity, animated: true, completion: nil)
            call.resolve()
        }
    }

    private func sanitize(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let s = String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return s.isEmpty ? "export" : s
    }

    @objc func saveTextFile(_ call: CAPPluginCall) {
        let name = sanitize(call.getString("name") ?? "export.txt")
        let content = call.getString("content") ?? ""
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            presentShare(items: [url], call)
        } catch {
            presentShare(items: [content], call)
        }
    }

    @objc func saveBlob(_ call: CAPPluginCall) {
        let name = sanitize(call.getString("name") ?? "export.bin")
        let b64 = call.getString("base64") ?? ""
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        if let data = Data(base64Encoded: b64), (try? data.write(to: url)) != nil {
            presentShare(items: [url], call)
        } else {
            presentShare(items: [b64], call)
        }
    }

    @objc func savePdfReport(_ call: CAPPluginCall) {
        let name = sanitize(call.getString("name") ?? "report.pdf")
        let json = call.getString("json") ?? "{}"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        if let data = PdfReportRenderer.render(json: json), (try? data.write(to: url)) != nil {
            presentShare(items: [url], call)
        } else {
            toast("PDF failed")
            call.resolve()
        }
    }
}

/// Native PDF rendering for the Pro tax report — the iOS mirror of the
/// Android PdfReport in MainActivity.java. The JS side computes all
/// figures (integer-cents math) and passes display strings; this type
/// only lays them out.
enum PdfReportRenderer {
    static func render(json: String) -> Data? {
        guard let data = json.data(using: .utf8),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let W = 612.0, H = 792.0, M = 48.0
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: W, height: H))
        let titleFont = UIFont.boldSystemFont(ofSize: 17)
        let metaFont = UIFont.systemFont(ofSize: 10)
        let headFont = UIFont.boldSystemFont(ofSize: 11.5)
        let bodyFont = UIFont.systemFont(ofSize: 10)
        let boldFont = UIFont.boldSystemFont(ofSize: 10)
        let smallFont = UIFont.systemFont(ofSize: 8)
        let dark = UIColor(red: 0.043, green: 0.165, blue: 0.247, alpha: 1)
        let metaC = UIColor(red: 0.267, green: 0.345, blue: 0.416, alpha: 1)
        let bodyC = UIColor(red: 0.078, green: 0.133, blue: 0.180, alpha: 1)
        let smallC = UIColor(red: 0.408, green: 0.475, blue: 0.541, alpha: 1)
        let lineC = UIColor(red: 0.725, green: 0.784, blue: 0.831, alpha: 1)

        func draw(_ s: String, _ x: Double, _ y: Double, _ font: UIFont, _ color: UIColor) {
            (s as NSString).draw(at: CGPoint(x: x, y: y - font.ascender), withAttributes: [.font: font, .foregroundColor: color])
        }
        func drawRight(_ s: String, _ rightX: Double, _ y: Double, _ font: UIFont, _ color: UIColor) {
            let w = (s as NSString).size(withAttributes: [.font: font]).width
            draw(s, rightX - Double(w), y, font, color)
        }
        func line(_ y: Double, _ ctx: UIGraphicsPDFRendererContext) {
            ctx.cgContext.setStrokeColor(lineC.cgColor)
            ctx.cgContext.setLineWidth(0.7)
            ctx.cgContext.move(to: CGPoint(x: M, y: y))
            ctx.cgContext.addLine(to: CGPoint(x: W - M, y: y))
            ctx.cgContext.strokePath()
        }
        func footer(_ ctx: UIGraphicsPDFRendererContext) {
            let f = d["footer"] as? String ?? ""
            var idx = f.startIndex
            var y = H - M + 14
            while idx < f.endIndex {
                var end = f.index(idx, offsetBy: 105, limitedBy: f.endIndex) ?? f.endIndex
                if end < f.endIndex, let sp = f[idx..<end].lastIndex(of: " ") { end = sp }
                draw(String(f[idx..<end]).trimmingCharacters(in: .whitespaces), M, y, smallFont, smallC)
                y += 10
                idx = end < f.endIndex ? f.index(after: end) : end
            }
        }
        func trunc(_ s: String, _ n: Int) -> String {
            s.count <= n ? s : String(s.prefix(max(0, n - 1))) + "…"
        }

        do {
            return try renderer.pdfData { ctx in
                ctx.beginPage()
                var y = M + 6
                draw(d["title"] as? String ?? "Mileage Report", M, y, titleFont, dark); y += 18
                draw(d["period"] as? String ?? "", M, y, metaFont, metaC); y += 13
                draw(d["generated"] as? String ?? "", M, y, metaFont, metaC); y += 22
                draw("Summary by category", M, y, headFont, dark); y += 8
                line(y, ctx); y += 15
                if let sum = d["summary"] as? [[String: Any]] {
                    for r in sum {
                        draw(trunc(r["name"] as? String ?? "", 30), M, y, bodyFont, bodyC)
                        drawRight((r["miles"] as? String ?? "") + " mi", 400, y, bodyFont, bodyC)
                        drawRight("$" + (r["rate"] as? String ?? "") + "/mi", 472, y, bodyFont, bodyC)
                        drawRight(r["amount"] as? String ?? "", W - M, y, bodyFont, bodyC)
                        y += 14
                    }
                }
                y += 2; line(y, ctx); y += 16
                draw("Total", M, y, boldFont, bodyC)
                drawRight((d["totalMiles"] as? String ?? "") + " mi", 400, y, boldFont, bodyC)
                drawRight(d["totalAmount"] as? String ?? "", W - M, y, boldFont, bodyC)
                y += 26
                draw("Trips", M, y, headFont, dark); y += 8
                line(y, ctx); y += 15
                if let trips = d["trips"] as? [[String: Any]] {
                    for t in trips {
                        if y > H - M - 26 {
                            footer(ctx)
                            ctx.beginPage()
                            y = M + 6
                            draw("Mileage Report — continued", M, y, headFont, dark); y += 20
                        }
                        draw(t["date"] as? String ?? "", M, y, bodyFont, bodyC)
                        draw(trunc(t["category"] as? String ?? "", 16), 128, y, bodyFont, bodyC)
                        drawRight((t["miles"] as? String ?? "") + " mi", 330, y, bodyFont, bodyC)
                        drawRight(t["amount"] as? String ?? "", 402, y, bodyFont, bodyC)
                        draw(trunc(t["purpose"] as? String ?? "", 30), 424, y, bodyFont, bodyC)
                        y += 13.5
                    }
                }
                footer(ctx)
            }
        } catch {
            return nil
        }
    }
}
