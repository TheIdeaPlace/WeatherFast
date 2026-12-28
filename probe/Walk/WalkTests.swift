import Vision
import XCTest

/// Temporary: opens WeatherFast's screens and prints every button in the bars, and any button
/// anywhere that has no name.
final class WalkTests: XCTestCase {
    var app = XCUIApplication(bundleIdentifier: "com.weatherfast.app")
    var pose = ProcessInfo.processInfo.environment["WALK_POSE"] ?? "as-is"
    let out = ProcessInfo.processInfo.environment["WALK_OUT"]
    func say(_ s: String) { print("WALK|\(pose)|" + s.replacingOccurrences(of: "\n", with: " ")) }

    override func setUp() {
        continueAfterFailure = true
        // Only the iOS 27.3 simulator can be opened; older ones start closed, so a closed walk leaves it alone.
        if pose.hasPrefix("open"), #available(iOS 27.1, *), let hinge = XCUIDevice.shared.hinge {
            hinge.angle = .pi
            sleep(8)
            say("hinge \(hinge.angle)")
        }
        if pose == "open-tall" { XCUIDevice.shared.orientation = .portrait }
        if pose == "open-wide" { XCUIDevice.shared.orientation = .landscapeLeft }
        sleep(3)
    }

    // MARK: What's on a screen

    func record(_ name: String, wait: UInt32 = 2) {
        sleep(wait)
        guard let root = try? app.snapshot() else { say("\(name)|NO SNAPSHOT"); return }
        say("\(name)|SCREEN|\(Int(root.frame.width))x\(Int(root.frame.height))")
        look(name)
        var seen = Set<String>()
        func visit(_ e: XCUIElementSnapshot, bar: String?, scrolls: Bool) {
            var bar = bar, scrolls = scrolls
            switch e.elementType {
            case .navigationBar: bar = "nav '\(e.identifier)'"; say("\(name)|BAR|\(e.identifier)|\(rect(e.frame))")
            case .tabBar: bar = "tab"; say("\(name)|TABBAR|\(rect(e.frame))")
            case .toolbar: bar = "toolbar"; say("\(name)|TOOLBAR|\(rect(e.frame))")
            case .table, .collectionView, .scrollView: if bar == nil { scrolls = true }
            case .button, .menuButton, .popUpButton, .link, .switch, .tab, .searchField, .textField, .segmentedControl, .menuItem:
                let unnamed = e.label.isEmpty && ![.searchField, .textField, .segmentedControl].contains(e.elementType)
                if unnamed || bar != nil || !scrolls {
                    let line = "\(unnamed ? "UNNAMED" : "item")|type \(e.elementType.rawValue)|\(e.label)|id \(e.identifier)|\(rect(e.frame))|\(bar ?? (scrolls ? "in content" : "floating"))|\(e.isEnabled ? "" : "disabled")"
                    if seen.insert(line).inserted { say("\(name)|" + line) }
                }
            default: break
            }
            for c in e.children { visit(c, bar: bar, scrolls: scrolls) }
        }
        visit(root, bar: nil, scrolls: false)
        try? app.performAccessibilityAudit(for: .sufficientElementDescription) { issue in
            self.say("\(name)|AUDIT|\(issue.compactDescription)|\(issue.element?.elementType.rawValue ?? 0)|\(issue.element?.identifier ?? "-")|\(self.rect(issue.element?.frame ?? .zero))")
            return true
        }
    }
    /// Keeps a picture on this Mac for comparing, and prints the words in the bars with where they are.
    func look(_ name: String) {
        guard let out else { return }
        let shot = XCUIScreen.main.screenshot()
        let dir = URL(fileURLWithPath: out)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: dir.appendingPathComponent(name.replacingOccurrences(of: " ", with: "-") + ".png"))
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        if let cg = shot.image.cgImage { try? VNImageRequestHandler(cgImage: cg).perform([request]) }
        let size = shot.image.size
        for r in (request.results ?? []).sorted(by: { $0.boundingBox.maxY > $1.boundingBox.maxY }) {
            let b = r.boundingBox
            print("OCR|\(name)|\(r.topCandidates(1).first?.string ?? "")|\(Int(b.minX * size.width)),\(Int((1 - b.maxY) * size.height)) \(Int(b.width * size.width))x\(Int(b.height * size.height))")
        }
    }
    func rect(_ r: CGRect) -> String { r.isInfinite || r.isNull ? "-" : "\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))" }

    // MARK: Moving around

    /// Taps the first button, cell or link whose label starts with the text, scrolling to it.
    @discardableResult
    func tap(_ start: String, swipes: Int = 5, wait: TimeInterval = 10) -> Bool {
        let p = NSPredicate(format: "label BEGINSWITH[c] %@ AND elementType IN {9, 75, 39, 58, 54, 40}", start)
        for i in 0...swipes {
            let q = app.descendants(matching: .any).matching(p)
            if q.firstMatch.waitForExistence(timeout: i == 0 ? wait : 1) {
                let window = app.windows.firstMatch.frame
                for e in q.allElementsBoundByIndex.prefix(4) where e.exists {
                    let f = e.frame
                    if f.midY > 60, f.midY < window.maxY - 40, f.width > 0 { e.tap(); return true }
                }
            }
            app.swipeUp()
        }
        say("MISS|\(start)")
        return false
    }
    /// A bar button, wherever the bar is.
    @discardableResult
    func press(_ label: String) -> Bool {
        let b = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", label)).firstMatch
        guard b.waitForExistence(timeout: 6) else { say("MISS|bar button \(label)"); return false }
        b.tap(); sleep(1); return true
    }
    @discardableResult
    func back() -> Bool {
        let named = app.buttons.matching(identifier: "BackButton").firstMatch
        let b = named.waitForExistence(timeout: 4) ? named : app.navigationBars.buttons.firstMatch
        guard b.waitForExistence(timeout: 3) else { say("MISS|Back"); return false }
        let before = app.navigationBars.firstMatch.identifier
        b.tap(); sleep(2)
        say("BACK|from \(before) to \(app.navigationBars.firstMatch.identifier)")
        return true
    }
    /// A row of a list, by its place.
    func row(_ n: Int) -> Bool {
        let c = app.cells.element(boundBy: n)
        guard c.waitForExistence(timeout: 10) else { say("MISS|row \(n)"); return false }
        let inside = c.buttons.firstMatch
        (inside.exists ? inside : c).tap(); return true
    }
    /// Only a button, not a switch with the same name.
    func onto(_ start: String) -> Bool {
        for _ in 0...8 {
            let b = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", start)).firstMatch
            if b.exists, b.frame.midY < app.windows.firstMatch.frame.maxY - 60 { b.tap(); return true }
            app.swipeUp()
        }
        say("MISS|button \(start)"); return false
    }
    func start(_ tab: String? = nil) {
        app.terminate()
        app.launchArguments = ["-feature_radar_loop_enabled", "YES"]  // Off unless turned on in Developer Settings
        app.launch(); sleep(6)
        for owner in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
            for ok in ["Allow While Using App", "Allow Once"] where owner.alerts.buttons[ok].exists { owner.alerts.buttons[ok].tap(); sleep(1) }
        }
        if let tab {
            let b = app.buttons[tab].firstMatch
            if b.waitForExistence(timeout: 5) { b.tap(); sleep(2) } else { say("MISS|tab \(tab)") }
        }
    }
    func action(_ item: String) -> Bool {
        guard tap("Actions menu") else { return false }
        sleep(1); return press(item)
    }

    // MARK: The walk

    func test1MyCities() {
        start(); record("My Cities", wait: 5)
        if press("Next day") { record("My Cities, tomorrow"); press("Go to today") }
        if press("Add Location") { record("Add Location"); press("Cancel") }
        record("My Cities, again")
    }
    func test2City() {
        start(); guard tap("Madison") else { return }
        record("City", wait: 6)
        app.swipeUp(); record("City, scrolled")
        app.swipeDown(); app.swipeDown()
        for item in ["View Historical Weather", "Expected Precipitation", "Radar", "Weather Around Me"] {
            if action(item) { record("City, " + item, wait: 8) } else { continue }
            if item == "View Historical Weather", press("Open calendar") { record("Select Date"); press("Cancel") }
            if item == "Radar", press("About Radar") { record("About Radar"); press("Done") }
            if item == "Radar", tap("Weather for", swipes: 4) { record("Radar, weather page", wait: 6); back() }
            if item == "Weather Around Me", press("Weather Around Me Settings") { record("Weather Around Me Settings"); press("Done") }
            if item == "Weather Around Me", tap("View Full Detail") || tap("North") { record("Weather Around Me, a city", wait: 6); back() }
            sleep(1); press("Done")
        }
        if tap("Tomorrow,", swipes: 12) { record("Day details", wait: 3); back(); record("City, after Back") }
        app.swipeDown(); back()
    }
    func test3Browse() {
        start("Browse"); record("Browse")
        if tap("United States") {
            record("States")
            if tap("Alaska") {
                record("Alaska cities", wait: 8)
                if row(0) { record("Browse, a city", wait: 6); back() }
                app.swipeUp(); record("Alaska cities, scrolled"); back()
            }
            back()
        }
        if tap("International") { record("Countries"); if tap("Argentina") { record("Argentina cities", wait: 8); back() }; back() }
        if tap("Places of the World") {
            record("Places of the World")
            if tap("Bridges") || tap("Famous Bridges") { record("A place category", wait: 8); back() }
            back()
        }
    }
    func test4RadarAndAlerts() {
        start("Browse")
        if tap("Browse Radar Stations") {
            record("Radar Stations", wait: 8)
            if row(1) { record("Station radar", wait: 10); back() }
            back()
        }
        if tap("Browse Alerts") {
            record("Browse Alerts")
            if tap("Europe") { record("Europe alerts", wait: 4); back() }
            if tap("United States") {
                record("U.S. alerts", wait: 12)
                let group = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'warning' OR label CONTAINS[c] 'advisory' OR label CONTAINS[c] 'watch' OR label CONTAINS[c] 'statement'")).firstMatch
                if group.waitForExistence(timeout: 8) {
                    group.tap(); record("Alert group", wait: 3)
                    if row(0) || row(1) { record("Weather Alert", wait: 3); press("Done") }
                    back()
                } else { say("MISS|alert group") }
                back()
            }
        }
    }
    func test5Settings() {
        start("Settings"); record("Settings")
        app.swipeUp(); record("Settings, scrolled"); app.swipeDown(); app.swipeDown()
        if press("Edit weather fields order") { record("Settings, editing"); press("Done"); press("Edit weather fields order"); start("Settings") }
        if tap("User Guide", swipes: 25) { record("User Guide", wait: 3); back() }
        if tap("Data Sources", swipes: 6) { record("Data Sources", wait: 3); back() }
        if tap("Developer Settings", swipes: 6) {
            record("Developer Settings", wait: 3)
            if onto("My Data") { record("My Data", wait: 3); press("Done") }
            press("Done")
        }
    }
    func test7Short() {
        start(); guard tap("Madison") else { return }
        if action("Weather Around Me") {
            record("City, Weather Around Me", wait: 8)
            if press("Weather Around Me Settings") { record("Weather Around Me Settings"); press("Done"); sleep(2) }
            if tap("View Full Detail") || tap("North") { record("Weather Around Me, a city", wait: 6); back() }
            press("Done"); sleep(2)
        }
        if tap("Tomorrow,", swipes: 12) { record("Day details", wait: 3); back(); record("City, after Back") }
        start(); guard tap("Madison"), action("Radar") else { return }
        sleep(8)
        if press("About Radar") { sleep(3); record("About Radar"); press("Done"); sleep(3); record("Radar, after About's Done") }
        if tap("Weather for Madison") { record("Radar, weather page", wait: 6); back(); record("Radar, after Back") }
        press("Done"); sleep(2); record("City, after Radar's Done")
    }
    /// The same bars in an app with none of WeatherFast's code.
    func test6Sample() {
        app = XCUIApplication(bundleIdentifier: "com.probe.BarSample")
        app.launchArguments = ["-kind", "swiftui"]; app.launch(); sleep(3)
        record("Sample SwiftUI, first"); if tap("Open") { record("Sample SwiftUI, second"); back() }
        app.terminate()
        app.launchArguments = ["-kind", "uikit"]; app.launch(); record("Sample UIKit, second", wait: 6)
    }
}
