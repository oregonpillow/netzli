import Testing

@testable import InternetBoxKit

@Suite("Function catalog")
struct FunctionCatalogTests {
    @Test("Every function is there once, with its group and method")
    func names() throws {
        #expect(FunctionCatalog.functions.count == Set(FunctionCatalog.functions.map(\.name)).count)
        let function = try #require(FunctionCatalog.function(named: "wifi.set_guest_enabled"))
        #expect(function.group == "wifi")
        #expect(function.method == "set_guest_enabled")
        #expect(function.changesSomething)
        #expect(FunctionCatalog.function(named: "devices.info")?.requiresPassword == false)
        #expect(FunctionCatalog.function(named: "nmc.backup")?.secretResult == true)
        #expect(FunctionCatalog.function(named: "wifi.start_wps_pairing") == nil, "left out (05)")
    }

    @Test("When to ask")
    func questions() throws {
        let wifi = try #require(FunctionCatalog.function(named: "wifi.set_enabled"))
        #expect(wifi.question(for: ["enable": false]) != nil)
        #expect(wifi.question(for: ["enable": true]) == nil)

        let reboot = try #require(FunctionCatalog.function(named: "nmc.reboot"))
        #expect(reboot.question(for: [:]) != nil)

        let schedule = try #require(FunctionCatalog.function(named: "scheduler.set_wifi_schedule"))
        let night: JSONValue = [["begin": "Mon 01:00", "end": "Mon 06:00"]]
        #expect(schedule.question(for: ["off_periods": night]) != nil, "enable is true by default")
        #expect(schedule.question(for: ["off_periods": night, "enable": false]) == nil)
        #expect(schedule.question(for: ["off_periods": [], "enable": true]) == nil)

        let read = try #require(FunctionCatalog.function(named: "wifi.summary"))
        #expect(read.question(for: [:]) == nil)
        #expect(!read.changesSomething)
    }

    @Test("Read-back names read functions of the app")
    func readBack() {
        for function in FunctionCatalog.functions {
            for name in function.readBack?.functions ?? [] {
                #expect(FunctionCatalog.function(named: name)?.action == .read, "\(function.name) reads back \(name)")
            }
        }
    }
}
