import SwiftUI

// The Workspace renders API data as native controls. It never loads the Ghost website.
@MainActor struct GhostWorkspaceView: View {
    @ObservedObject var store: GhostStore
    @ObservedObject var voice: GhostVoice
    @Binding var tab: Int
    @State private var settings = false
    @State private var refreshed = false

    var body: some View {
        NavigationStack {
            List {
                Section("Connection") {
                    Label(store.msiReachable ? "MSI connected" : "MSI not connected",
                          systemImage: store.msiReachable ? "checkmark.circle" : "wifi.slash")
                    LabeledContent("Model", value: store.health?.model ?? "Not available")
                    if !store.msiReachable {
                        Text("Connect to your authorized Tailscale network to use MSI. Local conversations remain available.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Your work") {
                    Button { tab = 0 } label: { Label("Open chat", systemImage: "bubble.left.and.bubble.right") }
                    Button { tab = 1 } label: { Label("Saved conversations", systemImage: "books.vertical") }
                    Button { tab = 3 } label: { Label("Voice", systemImage: "waveform") }
                    NavigationLink { GhostJobDashboard() } label: { Label("Task receipts", systemImage: "list.bullet.rectangle") }
                }
                Section("Tools and MSI") {
                    NavigationLink { GhostNativeSkills(store: store, tab: $tab) } label: {
                        Label("Skills", systemImage: "square.grid.2x2")
                    }
                    NavigationLink { GhostMonitor() } label: { Label("Performance", systemImage: "gauge") }
                    NavigationLink { GhostRemoteDesktop() } label: { Label("Remote desktop", systemImage: "display") }
                    NavigationLink { GhostBrowserControl() } label: { Label("MSI browser controls", systemImage: "safari") }
                    Button { settings = true } label: { Label("Projects, devices and settings", systemImage: "gearshape") }
                }
            }
            .navigationTitle("Ghost Workspace")
            .refreshable { await store.refresh(); await store.loadSettings() }
            .task {
                if !refreshed {
                    refreshed = true
                    await store.loadSettings()
                }
            }
            .sheet(isPresented: $settings) { GhostSettings(store: store, voice: voice) }
        }
    }
}

private struct GhostSkillCatalog: Decodable {
    let skills: [GhostNativeSkill]
}
private struct GhostNativeSkill: Decodable, Identifiable {
    var id: String { name }
    let name: String
    let title: String
    let description: String?
    let category: String?
    let action: String?
    let prompt: String?
}

@MainActor private struct GhostNativeSkills: View {
    @ObservedObject var store: GhostStore
    @Binding var tab: Int
    @State private var skills: [GhostNativeSkill] = []
    @State private var search = ""
    @State private var error = false
    @State private var loading = false

    private var filtered: [GhostNativeSkill] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return skills }
        return skills.filter {
            [$0.title, $0.description ?? "", $0.category ?? ""].joined(separator: " ").localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
            if loading { ProgressView("Loading skills") }
            if error { Label("Skills are unavailable. Pull down to retry.", systemImage: "wifi.slash") }
            if filtered.isEmpty && !loading && !error {
                Text("No matching skills").foregroundStyle(.secondary)
            }
            ForEach(filtered) { skill in
                if skill.action == "draft", let prompt = skill.prompt, !prompt.isEmpty {
                    Button {
                        guard store.canBranch, store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        store.draft = prompt
                        tab = 0
                    } label: { detail(skill) }
                    .disabled(!store.canBranch || !store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    detail(skill)
                }
            }
        }
        .navigationTitle("Skills")
        .searchable(text: $search, prompt: "Find a skill")
        .refreshable { await load() }
        .task { if skills.isEmpty { await load() } }
    }

    private func detail(_ skill: GhostNativeSkill) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(skill.title).font(.headline)
            if let description = skill.description {
                Text(description).font(.footnote).foregroundStyle(.secondary)
            }
            if let category = skill.category {
                Text(category).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let catalog = try await GhostAPI().get(GhostSkillCatalog.self, "/api/skills")
            var seen = Set<String>()
            skills = Array(catalog.skills.prefix(80)).filter { seen.insert($0.id).inserted }
            error = false
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { self.error = true }
        }
    }
}
