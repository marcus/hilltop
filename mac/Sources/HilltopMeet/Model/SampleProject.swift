import Foundation

/// People talking about a project: links, what changed in some code, and a lot of it.
extension Sample {
    public static let linksTalk = [
        ("Robin", "The new grip is in https://github.com/tinykart/hilltop/pull/12, and Lee has a question in https://github.com/tinykart/hilltop/pull/12#discussion_r1841."),
        ("Finch", "It was https://github.com/tinykart/hilltop/commit/8b0a7d1c2f4e6a8b0c2d4e6f8a0b2c4d6e8f0a1b that slowed the kart down. Look at https://github.com/tinykart/hilltop/blob/main/src/track/Corner.swift#L40-L52."),
        ("Lee", "I drew it from [the track plan](https://example.org/tiny-kart/plan). The measurements are at https://example.org/tiny-kart/measurements?corner=last&units=m"),
        ("Wren", "1. Merge https://github.com/tinykart/hilltop/pull/12 first.\n2. Then close https://github.com/tinykart/hilltop/issues/9.\n\nSomebody else’s: [hilltop #14](https://elsewhere.example/hilltop/14)"),
    ]
    public static let diffTalk = [
        ("Finch", """
        This holds the inner curb on every lap:

        ```diff
        diff --git a/src/track/Corner.swift b/src/track/Corner.swift
        --- a/src/track/Corner.swift
        +++ b/src/track/Corner.swift
        @@ -38,7 +38,8 @@ struct Corner {
             func grip(at speed: Double) -> Double {
                 // Wide corners need less.
        -        let base = 0.55
        -        return base * (1 - speed / 90)
        +        let base = 0.7
        +        let wear = tires.wear(after: laps)
        +        return max(0.3, base * (1 - speed / 90) - wear) // never less than the ice track has, however worn they are
             }
         }
        ```
        """),
        ("Lee", "In one line:\n```diff\n-drift_grip = 0.55\n+drift_grip = 0.7\n```"),
    ]
    public static let foldedTalk = [
        ("Robin", "Can you send all the laps?"),
        ("Finch", "Here they are.\n```\n" + (1...140).map { "lap \($0)\t\(String(format: "%.2f", 31.4 + Double(($0 * 37) % 90) / 100)) s\t\($0 % 9 == 0 ? "touched the curb" : "clean")" }.joined(separator: "\n") + "\n```\nLap 63 was the best one."),
        ("Lee", "```sh\nkart --track windmill --laps 200 --grip 0.7 --replay last-corner --compare build-48 --save laps.csv\n```"),
    ]
}
