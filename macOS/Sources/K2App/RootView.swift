import SwiftUI
import K2Core

// MARK: - Sidebar model

/// The destinations in the sidebar.
///
/// Replaces the Windows slide-out hamburger panel (`MainForm.SetupSidebarUI`,
/// `MainForm.cs:108-153`). The sidebar there is a `Panel` animated between 0 and 200 px by a 10 ms
/// timer, and it auto-closes on **any mouse movement over the form** (`MainForm.cs:887-890`) —
/// explicit non-goal 1. This is an ordinary `NavigationSplitView` sidebar: user-toggled, its width
/// remembered by AppKit, dismissed by nothing.
///
/// The Windows sidebar's items open **modal dialogs**; §8.1 says the browsing screens should switch
/// the detail column instead, and that is what `.materials` and `.printers` do.
enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case tag
    case materials
    case printers
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tag: return "Tag"
        case .materials: return "Materials"
        case .printers: return "Printers"
        case .settings: return "Settings"
        }
    }

    /// SF Symbols, replacing `menu/settings/manage/upload/download/format/memory.png` (§8.2).
    var symbol: String {
        switch self {
        case .tag: return "tag"
        case .materials: return "square.stack.3d.up"
        case .printers: return "printer"
        case .settings: return "gearshape"
        }
    }

    /// Sidebar grouping, mirroring the Windows headers `APP` / `PRINTER DATABASE` /
    /// `RFID FUNCTIONS` (`MainForm.cs:113,115,119`) without the `.ToUpper()` shouting — macOS
    /// sidebar sections style themselves.
    enum Group: String, CaseIterable, Identifiable {
        case rfid = "RFID"
        case database = "Printer Database"
        case app = "App"

        var id: String { rawValue }

        var items: [SidebarItem] {
            switch self {
            case .rfid: return [.tag]
            case .database: return [.materials, .printers]
            case .app: return [.settings]
            }
        }
    }

    var help: String {
        switch self {
        case .tag: return "Read and write spool tags"
        case .materials: return "Browse and edit the filament catalogue"
        case .printers: return "Manage printer databases"
        case .settings: return "App preferences (also ⌘,)"
        }
    }
}

// MARK: - Root

/// The app shell: sidebar plus detail column, with the toast overlay on top.
struct RootView: View {
    @ObservedObject var env: AppEnvironment

    /// Remembered per scene, so reopening the window lands where you left it.
    @SceneStorage("sidebarSelection") private var storedSelection: String?
    @State private var selection: SidebarItem = .tag
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
        } detail: {
            detail
                .frame(minWidth: Theme.windowMinWidth - Theme.sidebarMinWidth,
                       minHeight: Theme.windowMinHeight)
        }
        .navigationSplitViewStyle(.balanced)
        .toast(env.toasts)
        .onAppear {
            if let stored = storedSelection, let item = SidebarItem(rawValue: stored) {
                selection = item
            }
            env.monitor.start()
        }
        .onChange(of: selection) { _, new in storedSelection = new.rawValue }
    }

    private var sidebar: some View {
        List(selection: $selection) {
            ForEach(SidebarItem.Group.allCases) { group in
                Section(group.rawValue) {
                    ForEach(group.items) { item in
                        Label(item.title, systemImage: item.symbol)
                            .tag(item)
                            .help(item.help)
                            .accessibilityLabel(item.title)
                            .accessibilityHint(item.help)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: Theme.sidebarMinWidth,
                                        ideal: Theme.sidebarIdealWidth,
                                        max: Theme.sidebarMaxWidth)
        .accessibilityLabel("Sections")
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .tag:
            TagView(monitor: env.monitor, model: env.tagModel, settings: env.settings)
        case .materials:
            MaterialsPlaceholder()
        case .printers:
            PrintersPlaceholder()
        case .settings:
            SettingsPane(settings: env.settings, monitor: env.monitor)
                .navigationTitle("Settings")
        }
    }
}

// MARK: - Placeholders owned by the material/printer workstream

/// Stub for the materials screen. Replaced in place by the material/printer workstream.
struct MaterialsPlaceholder: View {
    var body: some View {
        ContentUnavailableView("Materials",
                               systemImage: "square.stack.3d.up",
                               description: Text("The filament catalogue screen is not built yet."))
    }
}

/// Stub for the printers screen. Replaced in place by the material/printer workstream.
struct PrintersPlaceholder: View {
    var body: some View {
        ContentUnavailableView("Printers",
                               systemImage: "printer",
                               description: Text("The printer database screen is not built yet."))
    }
}
