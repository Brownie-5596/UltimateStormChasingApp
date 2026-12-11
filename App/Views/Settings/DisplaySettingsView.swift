import SwiftUI
import StormRadioCore

/// The Radio tab: buttons, ticker and the new-warning flash.
struct DisplaySettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                NavigationLink { QuickButtonsEditor() } label: {
                    LabeledContent("Radio tab buttons", value: "\(model.settings.general.display.quickActions.count)")
                }
            } footer: {
                Text("Pick the few you use most; everything else is one tap away under More.")
            }
            Section {
                Toggle("Flash new warnings", isOn: $model.settings.general.display.flashBanner)
                IntStepper(title: "Only priority", value: $model.settings.general.display.flashMinimumPriority, range: 1...10, unit: "+")
                Button("Show a test flash") {
                    model.flash = Announcement(date: Date(), category: .warning, title: "Tornado Warning for Cleveland County (test)",
                                               spokenText: "", priority: 10, notify: false, kind: "Tornado Warning")
                }
            } header: {
                Text("New warning flash")
            } footer: {
                Text("A banner in the warning's color flashes a few times at the top of the screen, on any tab. Tap it to open the message. It's for new warnings and watches, entering a warning and storms heading your way (not updates or reports). Priorities are set per warning type under Warnings & watches.")
            }
            Section {
                Toggle("Scrolling ticker of alerts in range", isOn: $model.settings.general.display.ticker)
            } footer: {
                Text("Runs across the top of the Radio tab while anything is in range. With Reduce Motion on, it stays still.")
            }
        }
        .navigationTitle("Home screen")
    }
}

/// Choose and order the Radio tab's buttons.
struct QuickButtonsEditor: View {
    @EnvironmentObject var model: AppModel

    private var chosen: [QuickAction] { model.settings.general.display.quickActions }

    var body: some View {
        List {
            Section {
                ForEach(chosen, id: \.self) { a in
                    Label { Text(a.label) } icon: { Image(systemName: a.icon).foregroundStyle(a.color) }
                }
                .onMove { from, to in
                    var list = chosen
                    list.move(fromOffsets: from, toOffset: to)
                    model.settings.general.display.quickButtons = list.map(\.rawValue)
                }
                .onDelete { idx in
                    var list = chosen
                    list.remove(atOffsets: idx)
                    model.settings.general.display.quickButtons = list.map(\.rawValue)
                }
            } header: {
                Text("On the Radio tab")
            } footer: {
                Text("Drag to reorder. Six or nine fill the rows evenly (with More).")
            }
            Section("Add") {
                ForEach(QuickAction.allCases.filter { !chosen.contains($0) }, id: \.self) { a in
                    Button { model.settings.general.display.quickButtons.append(a.rawValue) } label: {
                        Label { Text(a.label).foregroundStyle(.primary) } icon: { Image(systemName: "plus.circle.fill").foregroundStyle(.green) }
                    }
                }
            }
            Section {
                Button("Back to the default buttons") {
                    model.settings.general.display.quickButtons = QuickAction.defaultOrder.map(\.rawValue)
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Radio tab buttons")
    }
}
