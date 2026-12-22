import SwiftUI
import WatchThreaderCore

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Session.ID?
    @State private var sessionToDelete: Session?

    var body: some View {
        NavigationSplitView {
            List(model.sessions, selection: $selection) { session in
                HStack(spacing: 8) {
                    AppIcon(path: session.target.path, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.target.name).lineLimit(1)
                        Text("\(Format.date(session.startedAt)) · \(Format.duration(session.summary.measuredTime))")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .contextMenu { Button("Delete…", role: .destructive) { sessionToDelete = session } }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationSplitViewColumnWidth(min: 220, ideal: 240)
        } detail: {
            if let session = model.sessions.first(where: { $0.id == selection }) {
                SessionDetailView(session: session, store: model.store) { sessionToDelete = session }
                    .id(session.id)
            } else {
                ContentUnavailableView(
                    model.sessions.isEmpty ? "No recordings yet" : "Select a recording",
                    systemImage: "waveform.path.ecg",
                    description: Text(model.sessions.isEmpty ? "Recordings appear here when you stop them." : ""))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
            }
        }
        .tint(Theme.stop)
        .containerBackground(Theme.background, for: .window)
        .toolbarBackground(Theme.background, for: .windowToolbar)
        // The newest recording is the one the user has just stopped.
        .onChange(of: model.sessions.first?.id, initial: true) { _, newest in selection = newest }
        .confirmationDialog(
            "Delete this recording of \(sessionToDelete?.target.name ?? "the app")?",
            isPresented: Binding(get: { sessionToDelete != nil }, set: { if !$0 { sessionToDelete = nil } }),
            presenting: sessionToDelete
        ) { session in
            Button("Delete", role: .destructive) { model.delete(session) }
        } message: { _ in
            Text("Its measurements will be removed from this Mac. This can't be undone.")
        }
    }
}
