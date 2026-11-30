import Foundation
import Testing

@testable import InternetBoxKit

/// The schedule editor's week (01 › Schedule editor): presets, drags, and the periods the router gets.
@Suite("Week grid")
struct WeekGridTests {
    static func at(_ day: Weekday, _ hour: Int, _ minute: Int = 0) -> Int {
        day.rawValue * WeekTime.day + hour * 3600 + minute * 60
    }

    static func period(_ begin: Int, _ end: Int) -> Schedule.Period {
        Schedule.Period(begin: begin, end: end)
    }

    @Test("School nights: Sunday to Thursday, 21:00–07:00, split at the week's end as the router needs")
    func schoolNights() throws {
        let grid = WeekGrid(.schoolNights)
        #expect(
            grid.periods == [
                Self.period(0, Self.at(.monday, 7)),
                Self.period(Self.at(.monday, 21), Self.at(.tuesday, 7)),
                Self.period(Self.at(.tuesday, 21), Self.at(.wednesday, 7)),
                Self.period(Self.at(.wednesday, 21), Self.at(.thursday, 7)),
                Self.period(Self.at(.thursday, 21), Self.at(.friday, 7)),
                Self.period(Self.at(.sunday, 21), WeekTime.week),
            ])
        #expect(try InternetBox.Scheduler.blockedPeriods(grid.periods) == grid.periods, "already in the router's form")
        guard case .parts(let parts) = grid.summary else {
            Issue.record("\(grid.summary)")
            return
        }
        #expect(parts.count == 1)
        let part = try #require(parts.first)
        #expect(Weekday.runs(of: Set(part.days)) == [Weekday.ClosedRun(first: .sunday, last: .thursday)])
        #expect(part.start == 21 * 60)
        #expect(part.end == 7 * 60)
        #expect(part.endsNextDay)
    }

    @Test("Every night, all week, and nothing")
    func otherPresets() throws {
        let everyNight = WeekGrid(.everyNight)
        #expect(everyNight.periods.count == 8, "seven nights, with Sunday's split")
        guard case .parts(let parts) = everyNight.summary else {
            Issue.record("\(everyNight.summary)")
            return
        }
        #expect(parts.map(\.days) == [Weekday.allCases])

        let allWeek = WeekGrid(.allWeek)
        #expect(allWeek.isFull)
        #expect(allWeek.periods == [Self.period(0, WeekTime.week)])
        #expect(allWeek.summary == .allWeek)
        #expect(Schedule(id: nil, isEnabled: true, periods: allWeek.periods).blocksAllWeek)

        let nothing = WeekGrid()
        #expect(nothing.isEmpty)
        #expect(nothing.periods.isEmpty)
        #expect(nothing.summary == .nothing)
    }

    @Test("A schedule's periods come back as they were; ones between steps cover the whole steps they touch")
    func fromPeriods() {
        let periods = WeekGrid(.schoolNights).periods
        #expect(WeekGrid(periods: periods).periods == periods)

        let uneven = WeekGrid(periods: [Self.period(Self.at(.monday, 21, 5), Self.at(.monday, 21, 20))])
        #expect(uneven.periods == [Self.period(Self.at(.monday, 21), Self.at(.monday, 21, 30))])
        #expect(WeekGrid(periods: [Self.period(-5, 0), Self.period(WeekTime.week, WeekTime.week + 900)]).isEmpty)
    }

    @Test("A drag covers the same steps on each day from one corner to the other, either way round")
    func drag() {
        var grid = WeekGrid()
        grid.set(
            true, from: WeekGrid.Cell(day: .friday, step: 91), to: WeekGrid.Cell(day: .monday, step: 84))
        #expect(
            grid.periods
                == [Weekday.monday, .tuesday, .wednesday, .thursday, .friday].map {
                    Self.period(Self.at($0, 21), Self.at($0, 23))
                })
        #expect(grid.runs(on: .wednesday) == [84..<92])
        #expect(grid.runs(on: .saturday).isEmpty)
        #expect(grid[WeekGrid.Cell(day: .tuesday, step: 84)])
        #expect(!grid[WeekGrid.Cell(day: .tuesday, step: 92)])

        // Allowing a part of it leaves a gap.
        grid.set(
            false, from: WeekGrid.Cell(day: .wednesday, step: 86), to: WeekGrid.Cell(day: .wednesday, step: 87))
        #expect(grid.runs(on: .wednesday) == [84..<86, 88..<92])
        #expect(WeekGrid.Cell(day: .monday, step: 200).step == 95, "cells stay in the day")
    }

    @Test("Times on several days: across midnight, from Sunday into Monday, and a whole day")
    func times() {
        var grid = WeekGrid()
        grid.set(true, on: [.sunday], from: 22 * 60, to: 6 * 60)
        #expect(
            grid.periods == [Self.period(0, Self.at(.monday, 6)), Self.period(Self.at(.sunday, 22), WeekTime.week)])
        #expect(grid.summary == Schedule(id: nil, isEnabled: true, periods: grid.periods).summary)

        var saturday = WeekGrid()
        saturday.set(true, on: [.saturday], from: 0, to: 0)
        #expect(saturday.periods == [Self.period(Self.at(.saturday, 0), Self.at(.sunday, 0))])

        saturday.set(false, on: [.saturday], from: 12 * 60, to: 13 * 60 + 10)
        #expect(saturday.runs(on: .saturday) == [0..<48, 53..<96], "widened to whole steps")
    }
}
