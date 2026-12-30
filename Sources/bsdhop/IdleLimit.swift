/// How long the machine may stay unused before it stops, written as 30m or 2h.
struct IdleLimit: CustomStringConvertible {
    let minutes: Int

    /// The unit is needed, as in ByteSize. At most a week.
    init?(_ text: String) {
        var digits = text.lowercased()
        guard let unit = digits.popLast(), let factor = ["m": 1, "h": 60][unit],
              digits.allSatisfy(\.isASCII), let number = Int(digits), (1...10080).contains(number),
              number * factor <= 10080
        else { return nil }
        minutes = number * factor
    }

    var duration: Duration { .seconds(minutes * 60) }
    var description: String { minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes)m" }
}
