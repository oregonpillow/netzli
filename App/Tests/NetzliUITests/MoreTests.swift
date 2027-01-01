import XCTest

/// More's controls in demo mode (07 › P3.4, 01 › More): each change goes through the demo's router and is read back.
final class MoreTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The speed test: the gauges while it runs, then its result, kept in the list; *Delete all results* asks first.
    /// The demo's test takes 26 s.
    @MainActor
    func testSpeedTest() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "speedTest")
        app.launch()
        expect("It takes about a minute and uses the whole connection", in: app)
        let download = app.element("downloadGauge")
        XCTAssertTrue(download.waitForExistence(timeout: 10))
        XCTAssertEqual(download.value as? String, "None yet")
        let start = app.buttons["startSpeedTest"]
        expectEnabled(start)
        start.tap()

        XCTAssertTrue(app.element("speedTestProgress").waitForExistence(timeout: 10))
        XCTAssertFalse(start.isEnabled, "one test at a time")
        let measuring = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS 'Gbit/s'"), object: download)
        wait(for: [measuring], timeout: 20)
        screenshot("Speed test", of: app)

        XCTAssertTrue(app.element("speedTestProgress").waitForNonExistence(timeout: 45))
        expect("Last test:", in: app)
        XCTAssertTrue((app.element("uploadGauge").value as? String ?? "").contains("Gbit/s"))
        XCTAssertTrue((app.element("pingGauge").value as? String ?? "").contains("ms"))
        expectEnabled(start)
        expect("Kept on this iPhone", in: app, scrolling: true)
        screenshot("Speed test result", of: app)

        let deleteAll = app.buttons["Delete all results"]
        app.scroll(to: deleteAll)
        deleteAll.tap()
        let confirm = app.buttons["Delete all"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(deleteAll.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.element(containing: "Last test:").exists)
    }

    /// The router's serial number and MAC address. *Restart router* asks first, with the *This iPhone* warning.
    /// "Restarting…" shows until the demo answers again, after 30 s; *Hide* shows the app meanwhile, with the banner.
    @MainActor
    func testRestart() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "router")
        app.launch()
        expect("Serial number", in: app)
        expect("MAC address", in: app)
        let restart = app.buttons["restart"]
        app.scroll(to: restart)
        expectEnabled(restart)
        restart.tap()
        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Restart")
        expectNow("Restart the router? Internet and Wi-Fi will be down for a few minutes.", in: app)
        expectNow("This iPhone will lose its connection to the router too.", in: app)
        confirm.tap()

        let restarting = app.element("restarting")
        XCTAssertTrue(restarting.waitForExistence(timeout: 10))
        expect("Internet and Wi-Fi are back in about 3 minutes.", in: app)
        screenshot("Restarting", of: app)
        app.buttons["Hide"].tap()
        XCTAssertTrue(restarting.waitForNonExistence(timeout: 5))
        expect("This takes a few minutes.", in: app)
        XCTAssertTrue(app.element(containing: "This takes a few minutes.").waitForNonExistence(timeout: 60))
        XCTAssertFalse(restarting.exists)
        expectEnabled(restart)
        expect("Running for", in: app)
    }

    /// The lights: a slider each, off and then 30 to 100 % in steps of 10 %, sent when it's let go. The router has them
    /// when Router opens again.
    @MainActor
    func testLights() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "router")
        app.launch()
        let status = app.sliders["StatusLight"]
        app.scroll(to: status)
        expectEnabled(status)
        status.adjust(toNormalizedSliderPosition: 0)
        expect(status, value: "Off")
        expectEnabled(status)
        // Where the middle is depends on the slider's frame: about 60 %, halfway from off to 100 %.
        status.adjust(toNormalizedSliderPosition: 0.5)
        let dimmed = NSPredicate(format: "value != %@ AND value != %@", "Off", 1.0.formatted(.percent))
        wait(for: [XCTNSPredicateExpectation(predicate: dimmed, object: status)], timeout: 10)
        expectEnabled(status)
        let brightness = status.value as? String ?? ""
        screenshot("Lights", of: app)

        app.goBack()
        app.open("Router")
        let again = app.sliders["StatusLight"]
        app.scroll(to: again)
        expect(again, value: brightness)
        expect(app.sliders["WirelessLight"], value: 1.0.formatted(.percent))
    }

    /// Home's quick actions: *Speed test* opens its screen, *Share Wi-Fi* and *Restart router* are there.
    @MainActor
    func testQuickActions() {
        let app = XCUIApplication.netzli("-reset", "-demo")
        app.launch()
        let share = app.buttons["Share Wi-Fi"]
        app.scroll(to: share)
        expectEnabled(share)
        XCTAssertTrue(app.buttons["restart"].exists)
        screenshot("Quick actions", of: app)
        app.open("Speed test")
        XCTAssertTrue(app.buttons["startSpeedTest"].waitForExistence(timeout: 5))
    }

    /// Settings › About links to the privacy policy and support pages (07 › P5.4).
    @MainActor
    func testAboutLinksPrivacyAndSupport() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "about")
        app.launch()
        for name in ["Privacy policy", "Support"] {
            let link = app.links[name]
            app.scroll(to: link)
            XCTAssertTrue(link.waitForExistence(timeout: 5), "no \(name) link")
        }
    }

    /// More › Shortcuts (07 › P6.5): the ideas for the app's actions, and a link that opens Shortcuts.
    @MainActor
    func testShortcutsPage() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-tab", "more")
        app.launch()
        app.open("Shortcuts")
        XCTAssertTrue(app.navigationBars["Shortcuts"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.links["Open Shortcuts"].exists, "no link to Shortcuts")
        expect("Guest Wi-Fi by the door", in: app)
        expect("Settings › Action Button › Shortcut", in: app, scrolling: true)
    }

    /// Settings › About › Report a problem (07 › P10.2, P10.3): the demo's report, with what went wrong, to copy or to
    /// open on GitHub, and the file of the demo's router's answers. The demo's router has been tested, so it doesn't
    /// ask how it goes.
    @MainActor
    func testReportAProblem() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-demoFail", "getWANStatus", "-open", "about")
        app.launch()
        XCTAssertTrue(app.links["Suggest an idea"].waitForExistence(timeout: 10))
        app.open("Report a problem")
        let report = app.element("report")
        XCTAssertTrue(report.waitForExistence(timeout: 10))
        expect("Netzli report", in: app)
        expect("in the demo", in: app)
        expect("read nmc.wan_status: refused, HTTP 500", in: app)
        XCTAssertFalse(app.element(containing: "Annas").exists, "no names")
        let copy = app.buttons["Copy"]
        app.scroll(to: copy)
        copy.tap()
        XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: 2))
        let answers = app.switches["addAnswers"]
        app.scroll(to: answers)
        answers.flip()
        let save = app.buttons["saveAnswers"]
        XCTAssertTrue(save.waitForExistence(timeout: 20), "the demo's router answers")
        XCTAssertTrue(save.label.hasPrefix("Save the file ("), save.label)
        app.scrollToEnd()
        XCTAssertTrue(app.buttons["Open on GitHub"].isHittable)
        XCTAssertFalse(app.buttons["Report how it goes"].exists)
        screenshot("Report a problem", of: app)
    }

    /// More › Network: a swipe deletes a fixed IP address, without asking.
    @MainActor
    func testDeleteFixedIP() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "network")
        app.launch()
        let pi = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Raspberry Pi")).firstMatch
        app.scroll(to: pi)
        XCTAssertTrue(pi.label.contains("192.168.0.53"), pi.label)
        pi.swipeLeft()
        let delete = app.buttons["Delete"]
        if delete.waitForExistence(timeout: 3) { delete.tap() }
        XCTAssertFalse(app.buttons["confirmChange"].waitForExistence(timeout: 2), "it doesn't ask")
        XCTAssertTrue(app.element(containing: "192.168.0.53").waitForNonExistence(timeout: 10))
    }

    /// (A) More › Router's backups (07 › P4.4): not without Advanced mode. With it: *Save a backup*, after Face ID or the
    /// passcode, in the system's save dialog; then *Restore a backup* with that file, which asks first with the *This
    /// iPhone* warning, and "Restarting…" until the demo answers again.
    @MainActor
    func testBackups() {
        let everyday = XCUIApplication.netzli("-reset", "-demo", "-open", "router")
        everyday.launch()
        expect("Running for", in: everyday)
        XCTAssertFalse(everyday.buttons["saveBackup"].exists)
        XCTAssertFalse(everyday.element(containing: "Backups").exists)

        let app = XCUIApplication.netzli("-reset", "-demo", "-advanced", "-open", "router")
        app.launch()
        let save = app.buttons["saveBackup"]
        app.scroll(to: save)
        expectEnabled(save)
        screenshot("Router, Advanced", of: app)
        // The system's save dialog, in On My iPhone.
        let saveFile = app.buttons["DOCPicker.actionButton"]
        tapAndUnlock(save, until: saveFile)
        XCTAssertTrue(saveFile.waitForExistence(timeout: 10))
        let name = app.textFields["DOCPicker.filenameTextField"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertTrue((name.value as? String)?.hasPrefix("internetbox-") == true)
        saveFile.tap()
        // A file of an earlier run.
        if app.buttons["Replace"].waitForExistence(timeout: 2) { app.buttons["Replace"].tap() }
        XCTAssertTrue(saveFile.waitForNonExistence(timeout: 10))
        XCTAssertFalse(app.alerts.firstMatch.exists, "it was saved")

        app.buttons["restoreBackup"].tap()
        let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "internetbox-")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10))
        file.tap()
        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertEqual(confirm.label, "Restore")
        expectNow(
            "Replace all settings with this backup? The router then restarts: internet and Wi-Fi will be down for a few minutes.",
            in: app)
        expectNow("This iPhone will lose its connection to the router too.", in: app)
        expect("internetbox-", in: app)
        screenshot("Restore a backup", of: app)
        confirm.tap()

        let restarting = app.element("restarting")
        XCTAssertTrue(restarting.waitForExistence(timeout: 10))
        app.buttons["Hide"].tap()
        XCTAssertTrue(restarting.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.element(containing: "This takes a few minutes.").waitForNonExistence(timeout: 60))
        expectEnabled(app.buttons["restoreBackup"])
        expect("Running for", in: app)
    }

    /// (A) More › Network's DNS servers for devices (07 › P4.3): not without Advanced mode. With it: the household's
    /// Pi-hole over IPv4 and the router over IPv6; an address checked as it's typed, saved without a question; a server
    /// for IPv6 in its short form; a public service filling in both fields; and the router again.
    @MainActor
    func testDNSServers() {
        let everyday = XCUIApplication.netzli("-reset", "-demo", "-open", "network")
        everyday.launch()
        expect("Router's address", in: everyday)
        XCTAssertFalse(everyday.element(containing: "DNS servers for devices").exists)

        let app = XCUIApplication.netzli("-reset", "-demo", "-advanced", "-open", "network")
        app.launch()
        let ipv4 = app.buttons["dns-ipv4"]
        let ipv6 = app.buttons["dns-ipv6"]
        app.scroll(to: ipv6)
        expect(ipv4, label: "IPv4, 192.168.0.53")
        expect(ipv6, label: "IPv6, The router")
        screenshot("Network, Advanced", of: app)

        ipv4.tap()
        XCTAssertTrue(app.navigationBars["DNS servers for IPv4"].waitForExistence(timeout: 5))
        let save = app.buttons["saveDNS"]
        XCTAssertFalse(save.isEnabled, "nothing changed")
        let first = app.textFields["dnsFirst"]
        first.replaceText(with: "192.168.0.")
        expect("“192.168.0.” isn't an IPv4 address, such as 192.168.1.53.", in: app)
        XCTAssertFalse(save.isEnabled)
        first.typeText("54")
        XCTAssertTrue(app.element("dnsProblem").waitForNonExistence(timeout: 5))
        app.textFields["dnsSecond"].tap()
        app.textFields["dnsSecond"].typeText("9.9.9.9")
        expectEnabled(save)
        screenshot("DNS servers", of: app)
        save.tap()
        XCTAssertFalse(app.buttons["confirmChange"].waitForExistence(timeout: 2), "it doesn't ask")
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        expect(ipv4, label: "IPv4, 192.168.0.54\n9.9.9.9")

        ipv6.tap()
        XCTAssertTrue(app.navigationBars["DNS servers for IPv6"].waitForExistence(timeout: 5))
        app.buttons["Other servers"].tap()
        XCTAssertFalse(save.isEnabled, "no server yet")
        first.tap()
        first.typeText("2606:4700:4700:0:0:0:0:1111")
        expectEnabled(save)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        expect(ipv6, label: "IPv6, 2606:4700:4700::1111")

        ipv4.tap()
        app.buttons["dnsServices"].tap()
        let quad9 = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Quad9")).firstMatch
        XCTAssertTrue(quad9.waitForExistence(timeout: 5))
        quad9.tap()
        XCTAssertEqual(first.value as? String, "9.9.9.9")
        XCTAssertEqual(app.textFields["dnsSecond"].value as? String, "149.112.112.112")
        app.buttons["The router (default)"].tap()
        expectEnabled(save)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        expect(ipv4, label: "IPv4, The router")
    }

    /// Internet blocking › *Add a device*: a device that isn't listed, then the schedule editor with its name. Saving
    /// all week, as it starts, blocks it always.
    @MainActor
    func testAddBlockedDevice() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "blocking")
        app.launch()
        let add = app.buttons["addBlockedDevice"]
        expectEnabled(add)
        add.tap()
        XCTAssertTrue(app.navigationBars["Add a device"].waitForExistence(timeout: 5))
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Raspberry")
        screenshot("Add a device", of: app)
        app.button(containing: "Raspberry Pi").tap()

        let editor = app.navigationBars["Raspberry Pi"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        expect("Block internet is off now. Saving turns it on.", in: app)
        editor.buttons["Save"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        expect("Raspberry Pi", in: app, scrolling: true)
    }

    /// The VPN's switch: off asks first, on doesn't. A VPN device's screen: *Can reach devices at home*, and *Delete VPN
    /// device*, which asks first and goes back to the list. The list's swipe asks too, and *Cancel* keeps the device.
    @MainActor
    func testVPN() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "remoteAccess")
        app.launch()
        let vpn = app.switches["vpnSwitch"]
        expect(vpn, value: "1")
        expectEnabled(vpn)
        vpn.flip()
        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Turn off")
        expectNow("Turn off the VPN?", in: app)
        confirm.tap()
        expect(vpn, value: "0")
        expectEnabled(vpn)
        vpn.flip()
        expect(vpn, value: "1")
        XCTAssertFalse(confirm.exists, "turning it on doesn't ask")

        app.open("Thomas-Laptop")
        XCTAssertTrue(app.navigationBars["Thomas-Laptop"].waitForExistence(timeout: 5))
        expect("Connected for 3 hours", in: app)
        let home = app.switches["vpnClientReachesHome"]
        expect(home, value: "1")
        home.flip()
        expect(home, value: "0")
        expectEnabled(home)
        screenshot("VPN device", of: app)
        app.goBack()
        expect("Internet only", in: app)

        app.open("Thomas-Laptop")
        let delete = app.buttons["deleteVPNDevice"]
        app.scroll(to: delete)
        delete.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Delete")
        expectNow("Delete “Thomas-Laptop”? Its configuration stops working.", in: app)
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Remote access"].waitForExistence(timeout: 10), "back to the list")
        XCTAssertTrue(app.element(containing: "Thomas-Laptop").waitForNonExistence(timeout: 5))
        expect("Anna-iPhone", in: app)

        // From the list, a swipe: it asks too, and Cancel keeps the device.
        let anna = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Anna-iPhone")).firstMatch
        anna.swipeLeft()
        let swiped = app.buttons["Delete"]
        if swiped.waitForExistence(timeout: 3), !confirm.exists { swiped.tap() }
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        expectNow("Delete “Anna-iPhone”?", in: app)
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(anna.exists)
    }

    /// A VPN device whose *Can connect* is off, deleted with a swipe while changes take 2 s, as on a real router: on iOS
    /// 27, a destructive swipe button made the list crash ("Invalid number of items in section"; 08, 2026-12-03). The
    /// app keeps running, asks first, and the device goes.
    @MainActor
    func testVPNDeviceSwipeDelete() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-demoDelay", "2", "-open", "remoteAccess")
        app.launch()
        let confirm = app.buttons["confirmChange"]
        app.open("Anna-iPhone")
        let on = app.switches["vpnClientOn"]
        expect(on, value: "1")
        on.flip()
        if confirm.waitForExistence(timeout: 3) { confirm.tap() }
        expect(on, value: "0")
        expectEnabled(on)
        app.goBack()
        let anna = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Anna-iPhone")).firstMatch
        XCTAssertTrue(anna.waitForExistence(timeout: 5))
        expect("Off", in: app)
        anna.swipeLeft()
        let swiped = app.buttons["Delete"]
        if swiped.waitForExistence(timeout: 3), !confirm.exists { swiped.tap() }
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        expectNow("Delete “Anna-iPhone”? Its configuration stops working.", in: app)
        confirm.tap()
        XCTAssertTrue(anna.waitForNonExistence(timeout: 15))
        XCTAssertEqual(app.state, .runningForeground)
        expect("Thomas-Laptop", in: app)
    }

    /// *Add a VPN device*: the name's rule, a name that's taken, then the configuration, as a QR code and *Send to
    /// WireGuard*. The new device is in the list, and its screen can show the configuration again.
    @MainActor
    func testAddVPNDevice() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "remoteAccess")
        app.launch()
        let add = app.buttons["addVPNDevice"]
        app.scroll(to: add)
        expectEnabled(add)
        add.tap()
        XCTAssertTrue(app.navigationBars["Add a VPN device"].waitForExistence(timeout: 5))
        let confirm = app.buttons["addVPNDeviceConfirm"]
        XCTAssertFalse(confirm.isEnabled, "no name yet")
        XCTAssertFalse(app.element("vpnNameProblem").exists, "no red while it's empty")
        expect("muellers.example.net", in: app)
        XCTAssertFalse(app.element("setUpDynDNS").exists, "with a DynDNS host name, no need")

        let name = app.textFields["vpnDeviceName"]
        name.replaceText(with: "Lena iPad")
        XCTAssertTrue(app.element("vpnNameProblem").waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.isEnabled)
        name.replaceText(with: "Anna-iPhone")
        expect("There's already a VPN device named “Anna-iPhone”.", in: app)
        XCTAssertFalse(confirm.isEnabled)
        name.replaceText(with: "Lena-iPad")
        XCTAssertTrue(app.element("vpnNameProblem").waitForNonExistence(timeout: 5))
        screenshot("Add a VPN device", of: app)
        tapAndUnlock(confirm, until: app.element("vpnQRCode"))

        XCTAssertTrue(app.element("vpnQRCode").waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["Lena-iPad"].exists)
        XCTAssertTrue(app.buttons["Send to WireGuard"].exists)
        expect("Keep it safe. It's kept on this iPhone only, so you can show it again", in: app)
        screenshot("VPN configuration", of: app)
        app.navigationBars["Lena-iPad"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Add a VPN device"].waitForNonExistence(timeout: 5))
        expect("Lena-iPad", in: app, scrolling: true)
        app.open("Lena-iPad")
        let show = app.buttons["showVPNConfiguration"]
        app.scroll(to: show)
        XCTAssertTrue(show.exists)
    }

    /// A VPN device added on this iPhone: *Show configuration*, after Face ID or the passcode, in a sheet that closes
    /// in the background. One added in the web interface has none.
    @MainActor
    func testShowVPNConfiguration() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "vpnClient:Thomas-Laptop")
        app.launch()
        let show = app.buttons["showVPNConfiguration"]
        app.scroll(to: show)
        XCTAssertTrue(show.waitForExistence(timeout: 10))
        screenshot("VPN device added here", of: app)
        let code = app.element("vpnQRCode")
        tapAndUnlock(show, until: code)
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Send to WireGuard"].exists)
        expect("Keep it safe. It's kept on this iPhone only: the router doesn't keep the private key.", in: app)
        screenshot("VPN configuration again", of: app)

        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(code.waitForNonExistence(timeout: 10), "it closes in the background")
        XCTAssertTrue(show.waitForExistence(timeout: 5))

        app.goBack()
        app.open("Anna-iPhone")
        XCTAssertTrue(app.navigationBars["Anna-iPhone"].waitForExistence(timeout: 5))
        let delete = app.element("deleteVPNDevice")
        app.scroll(to: delete)
        XCTAssertTrue(delete.exists)
        XCTAssertFalse(app.buttons["showVPNConfiguration"].exists, "added in the web interface")
    }
}
