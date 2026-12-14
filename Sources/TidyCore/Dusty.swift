import Foundation

/// A file gathers dust when nothing has happened to it for months: not opened, not changed, not
/// newly arrived. Any one recent date keeps it clean; a file with no dates at all is left alone.
public enum Dusty {
    public static let days = 90

    public static func isDusty(opened: Date?, added: Date?, modified: Date?, created: Date?, now: Date = Date(), days: Int = Dusty.days) -> Bool {
        let dates = [opened, added, modified, created].compactMap { $0 }
        guard let latest = dates.max() else { return false }
        return now.timeIntervalSince(latest) > Double(days) * 86_400
    }

    /// "3 months", "1 year": how long, said roughly.
    public static func age(of latest: Date, now: Date = Date()) -> String {
        let months = Int(now.timeIntervalSince(latest) / (30.44 * 86_400))
        if months >= 12 { let y = months / 12; return y == 1 ? "1 year" : "\(y) years" }
        return months == 1 ? "1 month" : "\(max(months, 1)) months"
    }
}
