import Foundation

extension Int64 {
    /// The size as Finder shows it, for example "1.2 GB". Uses decimal units.
    public var formattedBytes: String {
        let units = ["bytes", "KB", "MB", "GB", "TB", "PB"]
        var value = Double(self)
        var unit = 0
        while abs(value) >= 999.5, unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        if unit == 0 { return self == 1 ? "1 byte" : "\(self) bytes" }
        if unit == 1 { return "\(Int(value.rounded())) KB" }
        let decimals = abs(value) >= 99.95 ? 0 : (abs(value) >= 9.995 ? 1 : 2)
        var text = String(format: "%.\(decimals)f", value)
        if decimals > 0 {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return "\(text) \(units[unit])"
    }
}
