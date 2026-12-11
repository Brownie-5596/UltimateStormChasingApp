import SwiftUI
import StormRadioCore
import ChaseKit
import ChaseLogCore

/// A timestamped journal note ("dropping south to the warm front").
struct JournalEntrySheet: View {
    let chaseID: String
    var entry: JournalEntry?
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What are you thinking or doing?", text: $text, axis: .vertical).lineLimit(3...10)
                } footer: {
                    Text("Saved with the time and your position. Tap the keyboard's microphone to dictate.")
                }
                if let entry {
                    Section {
                        Button("Delete note", role: .destructive) {
                            if var c = ChaseLog.shared.chase(chaseID) {
                                c.journalEntries.removeAll { $0.id == entry.id }
                                ChaseLog.shared.update(c, saveNow: true)
                            }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(entry == nil ? "Journal note" : "Edit note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(); dismiss() }.disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { text = entry?.text ?? "" }
        }
    }

    private func save() {
        let log = ChaseLog.shared
        guard var c = log.chase(chaseID) else { return }
        if let entry, let i = c.journalEntries.firstIndex(where: { $0.id == entry.id }) {
            c.journalEntries[i].text = text
        } else {
            let p = log.currentPoint(maxAge: 600)
            c.journalEntries.append(JournalEntry(time: Date(), text: text, lat: p?.lat, lon: p?.lon))
        }
        log.update(c, saveNow: true)
    }
}

/// The decision journal: target, reasoning, backup, where you set up, what happened, lessons.
struct DecisionJournalView: View {
    let chaseID: String
    @ObservedObject private var log = ChaseLog.shared
    @State private var addNote = false
    @State private var editing: JournalEntry?

    var body: some View {
        let c = log.binding(chaseID)
        Form {
            field("Target", "Where you're headed", c.journal.target)
            field("Why", "Your reasoning: boundaries, CAPE, shear, CAMs…", c.journal.reasoning, lines: 4)
            field("Backup target", "If the first one busts", c.journal.backupTarget)
            field("Where you set up", "Town, road, or intersection", c.journal.setupPlace)
            field("What happened", "How the day played out", c.journal.whatHappened, lines: 4)
            field("Lessons", "What you'd do differently", c.journal.lessons, lines: 4)
            Section("Notes during the chase") {
                ForEach(c.wrappedValue.journalEntries.sorted { $0.time < $1.time }) { e in
                    Button { editing = e } label: {
                        VStack(alignment: .leading) {
                            Text(e.time.chaseLogClock).font(.caption).foregroundStyle(.secondary)
                            Text(e.text).foregroundStyle(.primary)
                        }
                    }
                }
                Button("Add a note", systemImage: "plus") { addNote = true }
            }
        }
        .navigationTitle("Decision journal")
        .sheet(isPresented: $addNote) { JournalEntrySheet(chaseID: chaseID) }
        .sheet(item: $editing) { e in JournalEntrySheet(chaseID: chaseID, entry: e) }
    }

    private func field(_ title: String, _ prompt: String, _ text: Binding<String>, lines: Int = 2) -> some View {
        Section(title) { TextField(prompt, text: text, axis: .vertical).lineLimit(lines...12) }
    }
}

/// Quick Kestrel entry: big fields for what the Kestrel 3000 shows.
struct KestrelEntrySheet: View {
    let chaseID: String
    var existing: KestrelReading?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var log = ChaseLog.shared
    @State private var r = KestrelReading(time: Date())

    var body: some View {
        NavigationStack {
            Form {
                Section("Temperature and moisture") {
                    NumberField(title: "Temperature", value: $r.tempF, unit: "°F", digits: 1)
                    NumberField(title: "Humidity", value: $r.humidity, unit: "%", digits: 0)
                    NumberField(title: "Dewpoint", value: $r.dewpointF, unit: "°F", digits: 1)
                }
                Section("Wind") {
                    NumberField(title: "Wind now", value: $r.windMph, unit: "mph", digits: 1)
                    NumberField(title: "Average", value: $r.windAvgMph, unit: "mph", digits: 1)
                    NumberField(title: "Max gust", value: $r.gustMph, unit: "mph", digits: 1)
                    NumberField(title: "From (direction)", value: $r.windFromDegrees, unit: "°", digits: 0)
                }
                Section {
                    NumberField(title: "Wind chill", value: $r.windChillF, unit: "°F", digits: 0)
                    NumberField(title: "Heat index", value: $r.heatIndexF, unit: "°F", digits: 0)
                    NumberField(title: "Pressure", value: $r.pressureInHg, unit: "inHg", digits: 2)
                    if let o = log.observation, let p = o.pressureInHg {
                        Button("Use \(o.stationID)'s pressure (\(String(format: "%.2f", p)) inHg)") { r.pressureInHg = p }
                    } else {
                        Button("Get pressure from the nearest station") { Task { await log.fetchObservation() } }
                            .disabled(log.observationLoading)
                    }
                } header: {
                    Text("Optional")
                } footer: {
                    Text("Leave dewpoint, wind chill or heat index empty and they're worked out when you save. The Kestrel 3000 has no barometer.")
                }
                Section("Note") {
                    TextField("Where, what's happening", text: Binding(get: { r.note ?? "" }, set: { r.note = $0.isEmpty ? nil : $0 }), axis: .vertical)
                }
                if existing != nil {
                    Section {
                        Button("Delete reading", role: .destructive) {
                            if var c = log.chase(chaseID) { c.kestrel.removeAll { $0.id == r.id }; log.update(c, saveNow: true) }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Kestrel reading")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); dismiss() }.disabled(r.isEmpty) }
            }
            .onAppear {
                if let existing { r = existing } else {
                    let p = log.currentPoint(maxAge: 600)
                    r.lat = p?.lat
                    r.lon = p?.lon
                }
            }
        }
    }

    private func save() {
        guard var c = log.chase(chaseID) else { return }
        let done = r.completed()
        if let i = c.kestrel.firstIndex(where: { $0.id == done.id }) { c.kestrel[i] = done } else { c.kestrel.append(done) }
        c.kestrel.sort { $0.time < $1.time }
        log.update(c, saveNow: true)
    }
}

/// A fill-up.
struct FuelEntrySheet: View {
    let chaseID: String
    var existing: FuelFill?
    @Environment(\.dismiss) private var dismiss
    @State private var f = FuelFill(time: Date())

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NumberField(title: "Gallons", value: $f.gallons, unit: "gal", digits: 3)
                    NumberField(title: "Price", value: $f.pricePerGallon, unit: "$/gal", digits: 3)
                    NumberField(title: "Total paid", value: $f.total, unit: "$", digits: 2)
                    if f.total == nil, let c = f.cost { LabeledContent("Total", value: Fmt.money(c)) }
                } footer: {
                    Text("Enter the total, or gallons and price.")
                }
                Section("Optional") {
                    NumberField(title: "Odometer", value: $f.odometer, unit: "mi", digits: 0)
                    TextField("Station / town", text: Binding(get: { f.place ?? "" }, set: { f.place = $0.isEmpty ? nil : $0 }))
                    DatePicker("Time", selection: $f.time)
                }
                if existing != nil {
                    Section {
                        Button("Delete fill-up", role: .destructive) {
                            let log = ChaseLog.shared
                            if var c = log.chase(chaseID) { c.fuel.removeAll { $0.id == f.id }; log.update(c, saveNow: true) }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Fuel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(); dismiss() }.disabled(f.cost == nil && f.gallons == nil) }
            }
            .onAppear {
                if let existing { f = existing } else {
                    let p = ChaseLog.shared.currentPoint(maxAge: 600)
                    f.lat = p?.lat
                    f.lon = p?.lon
                    f.place = AppModel.shared.pointInfo?.city
                }
            }
        }
    }

    private func save() {
        let log = ChaseLog.shared
        guard var c = log.chase(chaseID) else { return }
        if let i = c.fuel.firstIndex(where: { $0.id == f.id }) { c.fuel[i] = f } else { c.fuel.append(f) }
        c.fuel.sort { $0.time < $1.time }
        log.update(c, saveNow: true)
    }
}

/// Food, motel, gear…
struct ExpenseEntrySheet: View {
    let chaseID: String
    var existing: ChaseExpense?
    @Environment(\.dismiss) private var dismiss
    @State private var x = ChaseExpense(time: Date(), amount: 0)
    @State private var amount: Double?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Kind", selection: $x.kind) { ForEach(ChaseExpense.Kind.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                NumberField(title: "Amount", value: $amount, unit: "$", digits: 2)
                TextField("Note", text: Binding(get: { x.note ?? "" }, set: { x.note = $0.isEmpty ? nil : $0 }))
                if existing != nil {
                    Button("Delete", role: .destructive) {
                        let log = ChaseLog.shared
                        if var c = log.chase(chaseID) { c.expenses.removeAll { $0.id == x.id }; log.update(c, saveNow: true) }
                        dismiss()
                    }
                }
            }
            .navigationTitle("Other cost")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let log = ChaseLog.shared
                        x.amount = amount ?? 0
                        if var c = log.chase(chaseID) {
                            if let i = c.expenses.firstIndex(where: { $0.id == x.id }) { c.expenses[i] = x } else { c.expenses.append(x) }
                            log.update(c, saveNow: true)
                        }
                        dismiss()
                    }
                    .disabled((amount ?? 0) <= 0)
                }
            }
            .onAppear { if let existing { x = existing; amount = existing.amount } }
        }
    }
}
