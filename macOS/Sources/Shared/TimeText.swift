import Foundation

enum TimeText {
    /// 3.25 → "0:03.25", 3725 → "1:02:05". Always with a point, as timecodes are written.
    static func string(_ seconds: Double, decimals: Int) -> String {
        let duration = Duration.seconds(max(0, seconds))
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600
            ? .hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: decimals, roundFractionalSeconds: .toNearestOrAwayFromZero)
            : .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: decimals, roundFractionalSeconds: .toNearestOrAwayFromZero)
        return duration.formatted(.time(pattern: pattern).locale(Locale(identifier: "en_US_POSIX")))
    }
}
