import SwiftUI
import K2Core

// Minimal shell so the package builds and links end to end.
// Replaced by the real UI in the UI-* workstream.
@main
struct K2RFIDApp: App {
    var body: some Scene {
        WindowGroup("CFS-RFID") {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}

struct ContentView: View {
    @State private var readers: [String] = []
    @State private var status = "Not scanned"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("CFS-RFID").font(.largeTitle.bold())
            Text(status).font(.callout).foregroundStyle(.secondary)
            ForEach(readers, id: \.self) { Text($0).font(.system(.body, design: .monospaced)) }
            Button("Scan for readers") { scan() }
        }
        .padding(24)
        .frame(minWidth: 420, minHeight: 240, alignment: .topLeading)
        .onAppear { scan() }
    }

    private func scan() {
        do {
            let ctx = try PCSCContext()
            readers = try ctx.readerNames()
            status = readers.isEmpty ? "No reader connected" : "\(readers.count) reader(s) found"
        } catch {
            status = error.localizedDescription
        }
    }
}
