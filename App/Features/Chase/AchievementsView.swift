import SwiftUI
import ChaseKit
import ChaseLogCore

/// Chase › Achievements: milestones worked out from the log (nothing to set up).
struct AchievementsView: View {
    @ObservedObject private var log = ChaseLog.shared

    var body: some View {
        let all = Achievements.evaluate(.init(chases: log.chases, marks: log.marks, recoveries: log.recoveries))
        let unlocked = all.filter(\.unlocked).sorted { ($0.unlockedAt ?? .distantPast) > ($1.unlockedAt ?? .distantPast) }
        let locked = all.filter { !$0.unlocked }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(unlocked.count) of \(all.count) unlocked").font(.headline).foregroundStyle(.secondary)
                    if !unlocked.isEmpty {
                        grid(unlocked)
                    }
                    if !locked.isEmpty {
                        Text("Still to come").font(.title3.bold()).padding(.top, 6)
                        grid(locked)
                    }
                }
                .padding()
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Achievements")
        }
    }

    private func grid(_ list: [Achievement]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
            ForEach(list) { a in AchievementTile(a: a) }
        }
    }
}

struct AchievementTile: View {
    let a: Achievement

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: a.systemImage)
                .font(.system(size: 30))
                .frame(width: 50, height: 50)
                .foregroundStyle(a.unlocked ? .white : .secondary)
                .background(Circle().fill(a.unlocked ? Color.orange : Color.secondary.opacity(0.15)))
            VStack(alignment: .leading, spacing: 4) {
                Text(a.title).font(.headline)
                Text(a.detail).font(.callout).foregroundStyle(.secondary)
                if let d = a.unlockedAt {
                    Text(d.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.orange)
                } else if let p = a.progress {
                    ProgressView(value: min(1, max(0, p)))
                    if let t = a.progressText { Text(t).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
        .opacity(a.unlocked ? 1 : 0.75)
    }
}
