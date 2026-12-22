import SwiftUI
import UniformTypeIdentifiers
import WatchThreaderCore

/// Searchable list of open and installed apps.
struct AppPicker: View {
    let onPick: (Target) -> Void

    @State private var query = ""
    @State private var running: [Target] = []
    @State private var installed: [Target] = []
    @FocusState private var isSearching: Bool

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search apps", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($isSearching)
                .onSubmit { if let first = (matches(running) + matches(installed)).first { onPick(first) } }
                .padding(10)
            List {
                section("Open now", matches(running))
                section("Not open", matches(installed))
            }
            .listStyle(.sidebar)
            Divider()
            Button("Choose Another App…", action: chooseFile)
                .buttonStyle(.link)
                .padding(8)
        }
        .frame(width: 308, height: 380)
        .task {
            isSearching = true
            running = AppCatalog.running()
            let all = await Task.detached { AppCatalog.installed() }.value
            let open = Set(running.map { URL(filePath: $0.path).resolvingSymlinksInPath() })
            installed = all.filter { !open.contains(URL(filePath: $0.path).resolvingSymlinksInPath()) }
        }
    }

    @ViewBuilder private func section(_ title: String, _ targets: [Target]) -> some View {
        if !targets.isEmpty {
            Section(title) {
                ForEach(targets, id: \.self) { target in
                    Button { onPick(target) } label: {
                        HStack {
                            AppIcon(path: target.path, size: 20)
                            Text(target.name).lineLimit(1)
                            Spacer()
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(target.path)
                }
            }
        }
    }

    private func matches(_ targets: [Target]) -> [Target] {
        query.isEmpty ? targets : targets.filter { $0.name.localizedStandardContains(query) }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(filePath: "/Applications")
        if panel.runModal() == .OK, let target = panel.url.flatMap(AppCatalog.target) { onPick(target) }
    }
}
