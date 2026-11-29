import Foundation

/// A speed in the unit the app shows it in (04 › From counters to speeds, *Units*): kbit/s below 1 Mbit/s, Gbit/s
/// from 1 000 Mbit/s, otherwise Mbit/s, with up to three significant digits.
public struct BitRate: Sendable, Hashable {
    public enum Unit: String, Sendable, Hashable {
        case kbps = "kbit/s"
        case mbps = "Mbit/s"
        case gbps = "Gbit/s"
    }

    /// The figure in `unit`, rounded to three significant digits.
    public var value: Double
    public var unit: Unit

    public init(bitsPerSecond: Double) {
        let bits = bitsPerSecond.isFinite ? max(0, bitsPerSecond) : 0
        // Rounded before choosing the unit, so that 999.6 kbit/s shows as 1 Mbit/s.
        let kbps = Self.rounded(bits / 1_000)
        if kbps < 1_000 {
            (value, unit) = (kbps < 1 ? kbps.rounded() : kbps, .kbps)
            return
        }
        let mbps = Self.rounded(bits / 1_000_000)
        if mbps < 1_000 {
            (value, unit) = (mbps, .mbps)
            return
        }
        (value, unit) = (Self.rounded(bits / 1_000_000_000), .gbps)
    }

    /// Rounded to three significant digits. Scaled by whole powers of ten, so that e.g. 12.3 comes out as written.
    static func rounded(_ value: Double) -> Double {
        guard value > 0 else { return 0 }
        let exponent = Int(floor(log10(value)))
        if exponent >= 2 {
            let step = pow(10, Double(exponent - 2))
            return (value / step).rounded() * step
        }
        let scale = pow(10, Double(2 - exponent))
        return (value * scale).rounded() / scale
    }

    /// The figure, e.g. "85.2", "100" or "5".
    public func number(locale: Locale = .current) -> String {
        value.formatted(.number.precision(.significantDigits(1...3)).locale(locale))
    }

    /// e.g. "85.2 Mbit/s", for tools: the app writes the unit through its string catalog.
    public func formatted(locale: Locale = .current) -> String {
        "\(number(locale: locale)) \(unit.rawValue)"
    }
}
