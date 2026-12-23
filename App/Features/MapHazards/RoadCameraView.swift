import SwiftUI
import HazardsCore

/// The latest pictures of one 511 camera, each with when it was taken.
struct RoadCameraView: View {
    let camera: RoadCamera

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                ForEach(camera.views) { LatestPicture(title: $0.title, url: $0.url) }
                Text("From \(camera.state.name) 511. Pictures download only while this page is open.").font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
        }
        .navigationTitle(camera.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Gets the plow list from the owner's own PC, with the app key (only over https).
enum PlowLogRequest {
    static func data(_ url: URL) async throws -> Data {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        if url.scheme == "https", let key = KeychainStore.get(EngineKeys.appKey)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
        if code == 404 { throw Problem(text: "Your PC's engine is an older version without plows. Get the new engine folder.") }
        guard (200..<300).contains(code) else { throw code == 401 ? Problem(text: "Your PC answered, but the app key is missing or wrong.") : Problem(text: "Your PC answered with error \(code).") }
        return data
    }

    struct Problem: LocalizedError { var text: String; var errorDescription: String? { text } }
}
