import Foundation

public enum Format {
    private static func number(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",")
    }

    public static func bytes(_ value: Double, base: Double = 1024, whole: Bool = false) -> String {
        let units = ["Б", "КБ", "МБ", "ГБ", "ТБ"]
        var v = max(0, value)
        var i = 0
        while v >= base * 0.9995, i < units.count - 1 {
            v /= base
            i += 1
        }
        return number(v, whole || i < 2 || v >= 100 ? 0 : (i == 2 ? 1 : 2)) + " " + units[i]
    }

    /// For the menu bar, where every point counts.
    public static func shortRate(_ value: Double) -> String {
        var kb = max(0, value) / 1024
        // Two figures are enough, and the menu bar is drawn again less often.
        if kb >= 100, kb < 999.5 { kb = (kb / 10).rounded() * 10 }
        return kb < 999.5 ? number(kb, 0) + " КБ/с" : number(kb / 1024, kb / 1024 < 99.95 ? 1 : 0) + " МБ/с"
    }

    public static func rate(_ value: Double) -> String { bytes(value) + "/с" }

    public static func percent(_ value: Double, digits: Int = 1) -> String { number(value, digits) + "%" }

    public static func watts(_ value: Double) -> String { number(value, value < 1 ? 2 : 1) + " Вт" }

    public static func celsius(_ value: Double) -> String { number(value, 0) + " °C" }

    public static func duration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        if m < 1 { return "\(Int(seconds)) с" }
        if m < 60 { return "\(m) мин" }
        if m < 60 * 24 { return "\(m / 60) ч \(m % 60) мин" }
        return "\(m / 60 / 24) д \(m / 60 % 24) ч"
    }
}
