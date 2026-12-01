import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// A device's controls (07 › P3.2, 01 › Devices) with the demo's router: each change reaches what the device's screen
/// shows once it's read back.
@MainActor
@Suite("Device changes")
struct DeviceChangeTests {
    static let laptop = "02:00:00:00:00:05"
    static let ipad = "02:00:00:00:00:06"
    static let printer = "02:00:00:00:00:0D"
    static let pi = "02:00:00:00:00:0E"

    /// A Wednesday at 15:00, while Lena's iPad's schedule (every night, 21:00–07:00) allows it.
    static var wednesdayAfternoon: Date {
        Calendar.current.nextDate(
            after: .now, matching: DateComponents(hour: 15, minute: 0, weekday: 4), matchingPolicy: .nextTime) ?? .now
    }

    static func access(_ on: Bool, _ mac: String) -> Change<RouterAnswer> {
        Change(on ? "devices.block" : "devices.unblock", arguments: ["mac": .string(mac)], key: "access:\(mac)") {
            on ? try await $0.devices.block(mac: mac) : try await $0.devices.unblock(mac: mac)
        }
    }

    @Test("Block internet: a schedule that blocks all week and a time limit without a limit, both on; off keeps them")
    func blockInternet() async throws {
        let home = try await ChangeTests.Household()
        let devices = home.router.devices
        #expect(devices.schedule(for: Self.pi) == nil)

        #expect(await home.changes.perform(Self.access(true, Self.pi)).result != nil)
        let schedule = try #require(devices.schedule(for: Self.pi))
        #expect(schedule.isEnabled && schedule.blocksAllWeek)
        #expect(devices.blocked.contains(Self.pi))
        let limit = try #require(devices.timeLimits[Self.pi]?.value?.limit)
        #expect(limit.isEnabled && !limit.hasLimit)
        #expect(TimeLimitRows.words(for: limit) == "No time limit")
        #expect(RightNowButton.choice(for: schedule) == nil, "it never changes")

        #expect(await home.changes.perform(Self.access(false, Self.pi)).result != nil)
        #expect(devices.schedule(for: Self.pi)?.isEnabled == false)
        #expect(!devices.blocked.contains(Self.pi))
        #expect(devices.timeLimits[Self.pi]?.value?.limit?.isEnabled == false)
    }

    @Test("A new schedule replaces Block internet's and is on; Delete schedule leaves none")
    func setAndDeleteSchedule() async throws {
        let home = try await ChangeTests.Household()
        let devices = home.router.devices
        #expect(await home.changes.perform(Self.access(true, Self.pi)).result != nil)

        let set = await home.changes.perform(DeviceScheduleEditor.change(mac: Self.pi, grid: WeekGrid(.schoolNights)))
        #expect(set.result != nil)
        let schedule = try #require(devices.schedule(for: Self.pi))
        #expect(schedule.isEnabled && !schedule.blocksAllWeek)
        #expect(WeekGrid(periods: schedule.periods) == WeekGrid(.schoolNights))

        let (question, deleted) = await home.perform(
            Change(
                "scheduler.remove_device_schedule", arguments: ["mac": .string(Self.pi)], key: "schedule:\(Self.pi)",
                question: "Delete this schedule?", confirm: "Delete"
            ) { try await $0.scheduler.removeDeviceSchedule(mac: Self.pi) })
        #expect(question?.confirm == "Delete")
        #expect(deleted.result != nil)
        #expect(devices.schedule(for: Self.pi) == nil)
    }

    @Test("Right now: the opposite of what the schedule does, until it next changes; Follow the schedule ends it")
    func rightNow() async throws {
        let home = try await ChangeTests.Household(now: Self.wednesdayAfternoon)
        let devices = home.router.devices
        let before = try #require(devices.schedule(for: Self.ipad))
        #expect(before.override == .none && !before.isBlockingNow)
        #expect(RightNowButton.choice(for: before) == .blockUntilNextChange)

        func override(_ access: InternetBox.Scheduler.Access, untilNextChange: Bool) -> Change<RouterAnswer> {
            Change(
                "scheduler.override_device_schedule",
                arguments: [
                    "mac": .string(Self.ipad), "access": .string(access.rawValue),
                    "until_next_change": .bool(untilNextChange),
                ],
                key: "override:\(Self.ipad)"
            ) {
                try await $0.scheduler.overrideDeviceSchedule(
                    mac: Self.ipad, access: access, untilNextChange: untilNextChange)
            }
        }
        #expect(await home.changes.perform(override(.block, untilNextChange: true)).result != nil)
        let blocked = try #require(devices.schedule(for: Self.ipad))
        #expect(blocked.override == .blockUntilNextChange && blocked.isBlockingNow)
        #expect(devices.blocked.contains(Self.ipad))
        #expect(RightNowButton.choice(for: blocked) == .follow)

        #expect(await home.changes.perform(override(.schedule, untilNextChange: false)).result != nil)
        let following = try #require(devices.schedule(for: Self.ipad))
        #expect(following.override == .none && !following.isBlockingNow)
    }

    @Test("Right now's button: none for a schedule that's off, or that never changes and has no override")
    func rightNowChoice() {
        let nights = [Schedule.Period(begin: 21 * 3600, end: 31 * 3600)]
        let allWeek = [Schedule.Period(begin: 0, end: WeekTime.week)]
        func schedule(
            _ periods: [Schedule.Period], on: Bool = true, value: String = "Enable", lasting: String? = nil,
            temporary: Bool = false
        ) -> Schedule {
            Schedule(
                id: Self.pi, isEnabled: on, periods: periods, value: value, overrideState: lasting,
                temporaryOverride: temporary)
        }
        #expect(RightNowButton.choice(for: schedule(nights)) == .blockUntilNextChange)
        #expect(RightNowButton.choice(for: schedule(nights, value: "Disable")) == .allowUntilNextChange)
        #expect(RightNowButton.choice(for: schedule(nights, value: "Disable", temporary: true)) == .follow)
        #expect(RightNowButton.choice(for: schedule(nights, lasting: "Enable")) == .follow)
        #expect(RightNowButton.choice(for: schedule(nights, on: false)) == nil)
        #expect(RightNowButton.choice(for: schedule(allWeek, value: "Disable")) == nil)
        #expect(RightNowButton.choice(for: schedule(allWeek, lasting: "Enable")) == .follow)
        #expect(RightNowButton.choice(for: schedule([])) == nil)
    }

    @Test("A fixed IP address on the device's network, changed in place, and turned off again")
    func fixedAddress() async throws {
        let home = try await ChangeTests.Household()
        let devices = home.router.devices
        await devices.loadFixedAddresses()
        let printer = try #require(devices.device(Self.printer))
        #expect(DevicesStore.pool(of: printer) == .default)
        #expect(devices.fixedAddress(of: Self.printer, in: .default) == nil)

        let add = FixedAddressSheet.change(mac: Self.printer, ip: "192.168.0.60", pool: .default, replacing: false)
        #expect(add.function == "dhcp.add_static_lease")
        #expect(add.arguments == ["mac": .string(Self.printer), "ip": "192.168.0.60", "pool": "default"])
        #expect(add.key == "fixedIP:\(Self.printer)")
        #expect(await home.changes.perform(add).result != nil)
        #expect(devices.fixedAddress(of: Self.printer, in: .default)?.ipAddress == "192.168.0.60")

        // The router refuses a second one ("Lease is already static"): the sheet changes the one it has.
        #expect(await home.changes.perform(add).result == nil)
        let replace = FixedAddressSheet.change(mac: Self.printer, ip: "192.168.0.61", pool: .default, replacing: true)
        #expect(replace.function == "dhcp.change_static_lease")
        #expect(replace.key == "fixedIP:\(Self.printer)")
        let (question, replaced) = await home.perform(replace)
        #expect(question == nil, "it doesn't ask")
        #expect(replaced.result != nil)
        #expect(devices.fixedAddress(of: Self.printer, in: .default)?.ipAddress == "192.168.0.61")

        let delete = FixedAddressRows.delete(mac: Self.printer, pool: .default)
        #expect(delete.arguments == ["mac": .string(Self.printer), "pool": "default"])
        #expect(delete.key == "fixedIP:\(Self.printer)", "the device's switch shows its progress, also from Network")
        let (deleteQuestion, deleted) = await home.perform(delete)
        #expect(deleteQuestion == nil, "it doesn't ask")
        #expect(deleted.result != nil)
        #expect(devices.fixedAddress(of: Self.printer, in: .default) == nil)

        let visitor = try #require(devices.device("02:00:00:00:00:0F"))
        #expect(DevicesStore.pool(of: visitor) == .guest)
    }

    @Test("A new name and icon show once they're read back")
    func renameAndIcon() async throws {
        let home = try await ChangeTests.Household()
        let devices = home.router.devices
        let renamed = await home.changes.perform(
            Change("devices.rename", arguments: ["key": .string(Self.pi), "name": "Pi-hole"], key: "name:\(Self.pi)") {
                try await $0.devices.rename(key: Self.pi, name: "Pi-hole")
            })
        #expect(renamed.result != nil)
        #expect(devices.device(Self.pi)?.name == "Pi-hole")

        let typed = await home.changes.perform(
            Change(
                "devices.set_type", arguments: ["key": .string(Self.pi), "device_type": "storage"],
                key: "type:\(Self.pi)"
            ) { try await $0.devices.setType(key: Self.pi, deviceType: "storage") })
        #expect(typed.result != nil)
        #expect(devices.device(Self.pi)?.type == "storage")
    }

    @Test("Forget device asks first, then the device goes with its fixed IP address, schedule and time limit")
    func forget() async throws {
        let home = try await ChangeTests.Household()
        let devices = home.router.devices
        await devices.loadFixedAddresses()
        #expect(await home.changes.perform(Self.access(true, Self.laptop)).result != nil)
        #expect(devices.fixedAddress(of: Self.laptop, in: .default) != nil)
        #expect(devices.schedule(for: Self.laptop) != nil)
        #expect(devices.timeLimits[Self.laptop]?.value?.limit != nil)

        let woken = await home.changes.perform(
            Change("devices.wake_on_lan", arguments: ["mac": .string(Self.laptop)], key: "wake:\(Self.laptop)") {
                try await $0.devices.wakeOnLAN(mac: Self.laptop)
            })
        #expect(woken.result != nil)

        let forget = Change(
            "devices.remove", arguments: ["mac": .string(Self.laptop)], key: "forget:\(Self.laptop)",
            question: "Forget “Lena's laptop”?", confirm: "Forget"
        ) { try await $0.devices.remove(mac: Self.laptop) }
        let (question, kept) = await home.perform(forget, confirm: false)
        #expect(question?.confirm == "Forget")
        guard case .cancelled = kept else {
            Issue.record("\(kept)")
            return
        }
        #expect(devices.device(Self.laptop) != nil)

        let (_, forgotten) = await home.perform(forget)
        #expect(forgotten.result != nil)
        #expect(devices.device(Self.laptop) == nil)
        #expect(devices.fixedAddress(of: Self.laptop, in: .default) == nil)
        #expect(devices.schedule(for: Self.laptop) == nil)
        #expect(devices.timeLimits[Self.laptop]?.value?.limit == nil)
    }
}
