import Foundation

@main struct CheckMobilePresentation {
    static func issue(_ id: String, _ type: String, _ kind: String, timed: Bool? = nil) throws -> MobileTodayIssue {
        var value: [String: Any] = [
            "id": id, "type": type, "title": id, "detail": "Test", "evidence": [],
            "severity": "high", "priorityScore": 20, "deadline": "2026-11-26T15:00:00Z",
            "suggestedAction": "Review", "action": ["kind": kind, "href": "/test"], "freshness": ["state": "fresh"]
        ]
        if let timed { value["timeSensitive"] = timed }
        return try JSONDecoder().decode(MobileTodayIssue.self, from: JSONSerialization.data(withJSONObject: value))
    }
    static func main() throws {
        let input = try [
            issue("cutoff-a", "order_cutoff", "orders"),
            issue("count-a", "overdue_count", "spot_check"),
            issue("variance-b", "count_variance", "spot_check"),
            issue("cutoff-b", "order_cutoff", "orders"),
            issue("scheduled-count", "overdue_count", "spot_check", timed: true),
            issue("expiry-a", "imminent_expiry", "waste"),
            issue("expiry-b", "imminent_expiry", "waste")
        ]
        let groups = TodayPresentation.groups(input)
        precondition(groups.map(\.id) == ["timed:cutoff-a", "action:spot_check", "timed:cutoff-b", "timed:scheduled-count", "action:waste"])
        precondition(groups[1].issues.map(\.id) == ["count-a", "variance-b"], "Routine counts group despite freshness timestamps")
        precondition(groups[0].timed && groups[2].timed && groups[3].timed, "Timed tasks remain individually visible")
        precondition(groups.flatMap(\.issues).count == input.count, "Grouping must not lose alerts")
        precondition(TodayPresentation.groups([]).isEmpty)

        for theme in MobileTheme.websitePresets + [.newTheme(name: "Custom", accent: "#ffff00", secondary: "#00ffff", background: "#ffffff")] {
            precondition(theme.mode == "System", "Themes must not force an appearance")
            let light = theme.palette(dark: false), dark = theme.palette(dark: true)
            precondition(light.background != dark.background)
            for palette in [light, dark] {
                for surface in [palette.background, palette.panel, palette.panelStrong] {
                    precondition(MobileThemePalette.contrast(palette.accent, surface) >= 4.5, "Unreadable accent: \(theme.name ?? "custom")")
                    precondition(MobileThemePalette.contrast(palette.text, surface) >= 4.5)
                    precondition(MobileThemePalette.contrast(palette.muted, surface) >= 4.5)
                }
                precondition(MobileThemePalette.contrast(palette.buttonText, palette.accent) >= 4.5)
            }
        }
        var legacy = MobileTheme.standard
        legacy.mode = "Dark"
        precondition(legacy.palette(dark: false).background == MobileTheme.standard.palette(dark: false).background, "Legacy mode must not override selected appearance")
        print("Mobile presentation passed: grouped routine tasks, separate timed deadlines, stable server order, no lost alerts, adaptive presets/custom themes, legacy appearance migration and readable surfaces/buttons.")
    }
}
