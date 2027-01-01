import Foundation
import Testing

@testable import Netzli

/// 07 › P8.1: the iPad's windows, each with its own tabs and screens.
@MainActor
@Suite("Windows")
struct WindowTests {
    @Test("Each window has its own tabs; alerts open in the one in front; another router resets them all")
    func windows() throws {
        let test = TestStorage()
        defer { test.remove() }
        let home = AlertNotificationTests.home
        let office = AlertNotificationTests.office
        test.storage.saveProfiles(ProfilesFile(activeSerial: home.serialNumber, profiles: [home, office]))
        let app = AppModel(storage: test.storage)

        // Opened before a window shows, e.g. by the alert that started the app: the first window takes it.
        app.open(.router, on: home.serialNumber)
        let first = app.navigatorForNewWindow()
        #expect(first.tab == .more && first.morePath == [.router])
        let second = app.navigatorForNewWindow()
        #expect(second !== first && second.tab == .home && second.morePath.isEmpty)

        app.windowCameToFront(second)
        app.open(.internet, on: home.serialNumber)
        #expect(second.morePath == [.internet] && first.morePath == [.router])

        // Another router: every window goes back to Home.
        app.open(nil, on: office.serialNumber)
        #expect(app.activeSerial == office.serialNumber)
        #expect(first.tab == .home && first.morePath.isEmpty && second.tab == .home && second.morePath.isEmpty)

        // A router added in one window closes onboarding in every window.
        first.addingRouter = AddRouter()
        second.addingRouter = AddRouter()
        try app.add(AlertNotificationTests.profile("SN0000000003", "Holiday flat"), password: "secret")
        #expect(first.addingRouter == nil && second.addingRouter == nil)
        app.router?.stop()
    }
}
