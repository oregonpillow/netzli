import XCTest

/// More › Security in demo mode (07 › P4.2, 01 › Security (A)), only in Advanced mode; and the VPN's port, which the VPN
/// and a port forwarding rule don't share (01 › Remote access, 08 › H23).
final class SecurityTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Without Advanced mode, More has no Security and Home no alert for UPnP. With it: the alert; the firewall's mode,
    /// chosen without a question; UPnP; a rule added for a device from the list, checked as it's typed, renamed and
    /// deleted; and a device's rules on its screen.
    @MainActor
    func testSecurity() {
        let everyday = XCUIApplication.netzli("-reset", "-demo", "-tab", "more")
        everyday.launch()
        XCTAssertTrue(everyday.buttons["Internet blocking"].waitForExistence(timeout: 10))
        XCTAssertFalse(everyday.buttons["Security"].exists, "Security shows without Advanced mode")
        everyday.showTab("Home")
        expect("Internet is working", in: everyday)
        XCTAssertFalse(everyday.element(containing: "UPnP is on").exists)

        let app = XCUIApplication.netzli("-reset", "-demo", "-advanced")
        app.launch()
        expect("UPnP is on", in: app)
        app.showTab("More")
        app.open("Security")
        XCTAssertTrue(app.navigationBars["Security"].waitForExistence(timeout: 5))
        let strict = app.buttons["firewall-strict"]
        let standard = app.buttons["firewall-standard"]
        expectSelected(strict)
        expectEnabled(standard)
        standard.tap()
        XCTAssertFalse(app.buttons["confirmChange"].waitForExistence(timeout: 2), "it doesn't ask")
        expectSelected(standard)
        XCTAssertFalse(strict.isSelected)
        expect(app.switches["upnpSwitch"], value: "1")
        expect("Opened by the device itself (UPnP)", in: app, scrolling: true)
        screenshot("Security", of: app)

        let add = app.buttons["addRule"]
        app.scroll(to: add)
        expectEnabled(add)
        add.tap()
        XCTAssertTrue(app.navigationBars["Add a rule"].waitForExistence(timeout: 5))
        let save = app.buttons["saveRule"]
        XCTAssertFalse(save.isEnabled, "nothing entered yet")
        let name = app.textFields["ruleName"]
        name.tap()
        name.typeText("ssh")
        expect("There's already a rule named “ssh”.", in: app)
        name.replaceText(with: "minecraft")
        XCTAssertTrue(app.element(containing: "There's already a rule").waitForNonExistence(timeout: 5))
        app.buttons["ruleDevice"].tap()
        let pi = search("Raspberry", for: "target-Raspberry Pi", in: app)
        XCTAssertTrue(pi.label.contains("192.168.0.53, fixed IP address"), pi.label)
        pi.tap()
        XCTAssertTrue(app.navigationBars["Add a rule"].waitForExistence(timeout: 5))
        expect("Connections go to its fixed IP address, 192.168.0.53.", in: app)
        app.buttons["TCP"].tap()
        let port = app.textFields["rulePort"]
        port.tap()
        port.typeText("7547")
        expect("The router keeps port 7547 for itself.", in: app)
        XCTAssertFalse(save.isEnabled)
        // The field is right-aligned: a tap would put the cursor before the port.
        port.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "25565")
        expectEnabled(save)
        screenshot("Add a rule", of: app)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        let rule = app.buttons["rule-minecraft"]
        app.scroll(to: rule)
        XCTAssertTrue(rule.waitForExistence(timeout: 10))
        XCTAssertTrue(rule.label.contains("TCP 25565 → Raspberry Pi"), rule.label)

        rule.press(forDuration: 1)
        let rename = app.buttons["Rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.tap()
        XCTAssertTrue(app.navigationBars["minecraft"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the name has the focus")
        let delete = XCUIKeyboardKey.delete.rawValue
        name.typeText(String(repeating: delete, count: 9) + "ssh")
        expect("There's already a rule named “ssh”.", in: app)
        XCTAssertFalse(save.isEnabled)
        name.typeText(String(repeating: delete, count: 3) + "mc server")
        expectEnabled(save)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        let renamed = app.buttons["rule-mc server"]
        app.scroll(to: renamed)
        XCTAssertTrue(renamed.waitForExistence(timeout: 10))
        XCTAssertTrue(renamed.label.contains("TCP 25565 → Raspberry Pi"), renamed.label)
        XCTAssertFalse(rule.exists)

        renamed.swipeLeft()
        let confirm = app.buttons["confirmChange"]
        let deleteButton = app.buttons["Delete"]
        if deleteButton.waitForExistence(timeout: 3), !confirm.exists { deleteButton.tap() }
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Delete")
        expectNow("Delete “mc server”? Port 25565 is then no longer forwarded to “Raspberry Pi”.", in: app)
        confirm.tap()
        XCTAssertTrue(renamed.waitForNonExistence(timeout: 10))

        app.showTab("Devices")
        app.open("NAS")
        XCTAssertTrue(app.navigationBars["NAS"].waitForExistence(timeout: 5))
        let emby = app.buttons["rule-emby http"]
        app.scroll(to: emby)
        XCTAssertTrue(emby.waitForExistence(timeout: 10), "the device's rules")
        XCTAssertTrue(emby.label.contains("TCP 54180 → port 8096"), emby.label)
        XCTAssertTrue(app.buttons["addRule"].exists)
    }

    /// The DMZ: a device from the list asks first, and Home warns of it; *None* doesn't ask.
    @MainActor
    func testDMZ() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-advanced", "-open", "security")
        app.launch()
        let dmz = app.buttons["dmzDevice"]
        app.scroll(to: dmz)
        expectEnabled(dmz)
        XCTAssertTrue(dmz.label.contains("None"), dmz.label)
        dmz.tap()
        XCTAssertTrue(app.navigationBars["Exposed device"].waitForExistence(timeout: 5))
        expectSelected(app.buttons["noDevice"])
        search("Raspberry", for: "target-Raspberry Pi", in: app).tap()
        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Expose")
        expectNow("Expose “Raspberry Pi” to the internet?", in: app)
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Exposed device"].waitForNonExistence(timeout: 10))
        expectLabel(of: dmz, containing: "Raspberry Pi")

        app.showTab("Home")
        app.open("“Raspberry Pi” is exposed to the internet")
        XCTAssertTrue(app.navigationBars["Security"].waitForExistence(timeout: 5))
        app.scroll(to: dmz)
        expectEnabled(dmz)
        dmz.tap()
        app.buttons["noDevice"].tap()
        XCTAssertFalse(confirm.waitForExistence(timeout: 2), "None doesn't ask")
        XCTAssertTrue(app.navigationBars["Exposed device"].waitForNonExistence(timeout: 10))
        expectLabel(of: dmz, containing: "None")
    }

    /// The demo has the VPN on, and the rule for its port off. Turning the rule on asks to turn the VPN off first;
    /// turning the VPN on again asks to turn the rule off first.
    @MainActor
    func testVPNPort() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-advanced", "-open", "security")
        app.launch()
        let rule = app.switches["ruleSwitch-wireguard"]
        app.scroll(to: rule)
        expect(rule, value: "0")
        expectEnabled(rule)
        rule.flip()
        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Turn off VPN and turn on rule")
        expectNow("The router's VPN uses port 51820. Turn off the VPN and turn on this rule?", in: app)
        confirm.tap()
        expect(rule, value: "1")

        app.goBack()
        app.open("Remote access")
        let vpn = app.switches["vpnSwitch"]
        expect(vpn, value: "0")
        expectEnabled(vpn)
        vpn.flip()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Turn off rule and turn on VPN")
        expectNow("Port 51820 is forwarded to “NAS” (“wireguard”). Turn off this rule and turn on the VPN?", in: app)
        confirm.tap()
        expect(vpn, value: "1")
        XCTAssertFalse(app.element("vpnPortClash").exists, "no clash left")

        app.goBack()
        app.open("Security")
        app.scroll(to: rule)
        expect(rule, value: "0")
    }

    /// Searches the device picker for `text`, and gives the row with `identifier`: the list is long.
    @MainActor
    private func search(
        _ text: String, for identifier: String, in app: XCUIApplication, file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no search field", file: file, line: line)
        field.tap()
        field.typeText(text)
        let row = app.buttons[identifier]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no row “\(identifier)”", file: file, line: line)
        return row
    }

    /// Waits until `element` is selected, e.g. a choice with a checkmark.
    @MainActor
    private func expectSelected(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: element)
        XCTAssertEqual(
            XCTWaiter().wait(for: [selected], timeout: 10), .completed, "\(element.identifier) isn't chosen",
            file: file,
            line: line)
    }

    /// Waits until `element`'s label has `text`.
    @MainActor
    private func expectLabel(
        of element: XCUIElement, containing text: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let found = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)
        XCTAssertEqual(
            XCTWaiter().wait(for: [found], timeout: 10), .completed, "\(element.identifier) says “\(element.label)”",
            file: file, line: line)
    }
}
