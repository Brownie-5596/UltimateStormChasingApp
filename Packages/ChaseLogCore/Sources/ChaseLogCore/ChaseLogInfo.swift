import ChaseKit

/// Spec 06: the Chase tab's module manifest (sections, settings page, map layers, background jobs).
public enum ChaseLogInfo {
    public static let moduleID = "chaselog"

    /// Section ids on the Chase tab. `chase.mychase` replaces the foundation placeholder; `chase.chasers`
    /// (Storm Radio's Chasers) stays the foundation's, at order 1000.
    public enum Section {
        public static let myChase = "chase.mychase"
        public static let log = "chase.log"
        public static let winter = "chase.winter"
        public static let guides = "chase.guides"
        public static let achievements = "chase.achievements"
    }

    public enum Job {
        /// Every 30 s: record warnings and reports for the open chase, auto start/stop, fatigue reminders.
        public static let tick = "chaselog.tick"
    }

    public static let settingsPage = "chaselog.settings"

    public enum Layer {
        public static let marks = "chaselog.marks"
        public static let route = "chaselog.route"
    }

    public static let manifest = ModuleManifest(
        id: moduleID,
        name: "Chase log",
        sections: [
            ModuleSection(id: Section.myChase, tab: .chase, title: "My chase", systemImage: "flag.checkered", order: 0),
            ModuleSection(id: Section.log, tab: .chase, title: "Log & season", systemImage: "list.bullet.rectangle.portrait", order: 10),
            ModuleSection(id: Section.winter, tab: .chase, title: "Winter & recovery", systemImage: "snowflake", order: 20),
            ModuleSection(id: Section.guides, tab: .chase, title: "Guides", systemImage: "book", order: 30),
            ModuleSection(id: Section.achievements, tab: .chase, title: "Achievements", systemImage: "trophy", order: 40),
        ],
        settingsPages: [SettingsPage(id: settingsPage, title: "Chase log", systemImage: "flag.checkered")],
        mapLayers: [
            MapLayerInfo(id: Layer.marks, title: "My marks", group: .tools, systemImage: "mappin", defaultVisible: true, offline: true, order: 10),
            MapLayerInfo(id: Layer.route, title: "Today's chase route", group: .tools, systemImage: "point.topleft.down.to.point.bottomright.curvepath", defaultVisible: true, offline: true, order: 11),
        ],
        jobs: [
            BackgroundJob(id: Job.tick, title: "Chase log: warnings, reports, auto start, fatigue", everySeconds: 30, dataUse: .none, onlyWhileMonitoring: false),
        ])
}
