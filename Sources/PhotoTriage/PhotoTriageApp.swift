import SwiftUI

@main
struct PhotoTriageApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Photo Triage", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 900, minHeight: 600)
        }
        .commands {
            CommandMenu("Triage") {
                Button("Reset Import Records for This Folder…") {
                    model.pendingReset = .importRecords
                }
                .disabled(model.folder == nil || model.isImporting)

                Button("Reset All State for This Folder…") {
                    model.pendingReset = .everything
                }
                .disabled(model.folder == nil || model.isImporting)
            }
        }
    }
}
