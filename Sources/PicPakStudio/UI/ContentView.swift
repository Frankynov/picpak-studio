import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var store: Store
    @ViewState private var showTemplates = false
    @ViewState private var showPush = false
    @ViewState private var columns = NavigationSplitViewVisibility.all
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            // The system toggle sits wherever AppKit puts it after the window buttons; ours
            // lines up with the sidebar's trailing edge.
            LeftSidebar()
                .toolbar(removing: .sidebarToggle)
                .modifier(TrailingSidebarButton(button: sidebarButton, shown: columns != .detailOnly))
                // Outermost: applied any deeper, the split view never sees the limits.
                .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 320)
        } detail: {
            // The inspector sits under the toolbar, as in Pages or Keynote. As an `.inspector`
            // column it ran up into the toolbar, and toolbar items straddled its edge.
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    CanvasEditor(store: store)
                    Divider()
                    StatusBar()
                }
                .clipped()
                Divider()
                Inspector()
                    .frame(width: 280)
                    .clipped()
            }
        }
        .navigationTitle(store.windowTitle)
        .toolbar { toolbarContent }
        .modifier(FlushToolbarBand())
        .sheet(isPresented: $showTemplates) {
            TemplateChooser { template in
                if FileActions.confirmDiscard(store) {
                    RenderCache.shared.clear()
                    store.newDocument(template)
                }
            }
        }
        .sheet(isPresented: $showPush) {
            PushSheet().environmentObject(store)
        }
        .sheet(item: Binding(
            get: { updates.available },
            set: { if $0 == nil { updates.dismiss() } })) { release in
            UpdateSheet(release: release)
        }
        .task { await updates.checkInBackground() }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleDrop(providers)
        }
        .background(WindowConfigurator())
        .focusedSceneValue(\.store, store)
        .focusedSceneValue(\.showTemplates, $showTemplates)
        .focusedSceneValue(\.showPush, $showPush)
    }

    // MARK: - Toolbar

    /// Every control is built from a `Label`, so the toolbar's "Icon and Text" and
    /// "Text Only" modes have something to show. Items are spread across the three
    /// placements rather than piled into one trailing group.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            if columns == .detailOnly { sidebarButton }

            Button { showTemplates = true } label: {
                Label("New", systemImage: "doc.badge.plus")
            }
            .help("New from template")

            Button { FileActions.open(into: store) } label: {
                Label("Open", systemImage: "folder")
            }
            .help("Open a project")

            Button { FileActions.save(store) } label: {
                Label("Save", systemImage: "square.and.arrow.down")
            }
            .help("Save project")
        }

        ToolbarItemGroup(placement: .principal) {
            Button { store.undo() } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(!store.canUndo)

            Button { store.redo() } label: {
                Label("Redo", systemImage: "arrow.uturn.forward")
            }
            .disabled(!store.canRedo)

            Menu {
                Button("Zoom In") { store.zoom = min(CanvasZoom.range.upperBound, store.zoom + 0.5) }
                Button("Zoom Out") { store.zoom = max(CanvasZoom.range.lowerBound, store.zoom - 0.5) }
                Button("Zoom to Fit") { store.zoomToFit() }
                Divider()
                ForEach([1.0, 1.5, 2.0, 3.0, 4.0], id: \.self) { level in
                    Button("\(Int(level * 100))%") { store.zoom = level }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "plus.magnifyingglass")
                    Text("\(Int(store.zoom * 100))%")
                        .font(.system(size: 11, design: .monospaced))
                }
            }
            .help("Zoom")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Toggle("Rulers", isOn: $store.showRulers)
                Toggle("Grid", isOn: $store.showGrid)
                Toggle("Snap to Guides", isOn: $store.snapEnabled)
                Toggle("Bezel Margin", isOn: $store.showBleedGuides)
            } label: {
                Label("Guides", systemImage: "ruler")
            }
            .help("Grid, snapping and bezel margin")

            Toggle(isOn: $store.panelPreview) {
                Label("Panel Preview", systemImage: "eye.square")
            }
            .help("Show the exact bitmap the panel will paint. Edges harden, "
                  + "because e-paper has no in-between shades to soften them with.")

            Menu {
                Button("Export PNG (400 × 300)") {
                    FileActions.exportPNG(store, options: .init(scale: 1, quantize: true,
                                                                dither: .none, embedProject: true))
                }
                Button("Export PNG @2x") {
                    FileActions.exportPNG(store, options: .init(scale: 2, quantize: true,
                                                                dither: .none, embedProject: true))
                }
                Button("Export PNG @4x") {
                    FileActions.exportPNG(store, options: .init(scale: 4, quantize: true,
                                                                dither: .none, embedProject: true))
                }
                Divider()
                Button("Export Flat PNG (no project inside)") {
                    FileActions.exportPNG(store, options: .init(scale: 1, quantize: true,
                                                                dither: .none, embedProject: false))
                }
                Button("Copy Panel Image") { FileActions.copyPNGToPasteboard(store) }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .help("Export a PNG")

            Button { showPush = true } label: {
                Label("Push", systemImage: "dot.radiowaves.up.forward")
            }
            .help("Send to a PicPak panel via Tesserae")
        }
    }

    private var sidebarButton: some View {
        Button {
            withAnimation { columns = columns == .detailOnly ? .all : .detailOnly }
        } label: {
            Label(columns == .detailOnly ? "Show Sidebar" : "Hide Sidebar", systemImage: "sidebar.left")
        }
        .help(columns == .detailOnly ? "Show the tools and layers" : "Hide the tools and layers")
    }

    // MARK: - Drag and drop

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            Task { @MainActor in
                FileActions.receiveDrop(url, into: store)
            }
        }
        return true
    }
}

/// SwiftUI builds the window's `NSToolbar` without remembering its display mode, so a
/// switch to "Icon and Text" was forgotten at quit. This restores the mode we record
/// ourselves. Toolbar autosaving stays off: a saved item order outlives code changes and
/// put items over the wrong column.
struct WindowConfigurator: NSViewRepresentable {
    static let displayModeKey = "toolbar.displayMode"
    /// Stamped so the delegate can tell editor windows apart from the Settings window.
    static let editorWindowID = NSUserInterfaceItemIdentifier("picpak.editor")

    func makeNSView(context: Context) -> NSView {
        let probe = NSView(frame: .zero)
        DispatchQueue.main.async {
            probe.window?.identifier = Self.editorWindowID
            if let window = probe.window { CloseGuard.install(on: window) }
            guard let toolbar = probe.window?.toolbar else { return }
            if let stored = UserDefaults.standard.object(forKey: Self.displayModeKey) as? UInt,
               let mode = NSToolbar.DisplayMode(rawValue: stored) {
                toolbar.displayMode = mode
            }
        }
        return probe
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Asks about unsaved work while the window can still stay open.
///
/// Only quitting used to ask, and closing the last window quits: by then the window was gone,
/// so Cancel had nothing to go back to and the question came straight back. Everything else
/// is passed on to SwiftUI's own window delegate.
@MainActor
final class CloseGuard: NSObject, NSWindowDelegate {
    private static let guards = NSMapTable<NSWindow, CloseGuard>.weakToStrongObjects()
    nonisolated(unsafe) private weak var original: NSWindowDelegate?

    static func install(on window: NSWindow) {
        guard !(window.delegate is CloseGuard) else { return }
        let closeGuard = CloseGuard()
        closeGuard.original = window.delegate
        guards.setObject(closeGuard, forKey: window)
        window.delegate = closeGuard
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard original?.windowShouldClose?(sender) ?? true else { return false }
        let others = NSApp.windows.contains {
            $0 !== sender && $0.identifier == WindowConfigurator.editorWindowID && $0.isVisible
        }
        guard !others else { return true }
        guard FileActions.confirmDiscard(Store.shared) else { return false }
        // Answered: the quit that follows must not ask again.
        Store.shared.isDirty = false
        return true
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (original?.responds(to: selector) ?? false)
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
    }
}

// MARK: - Status bar

private struct StatusBar: View {
    @EnvironmentObject var store: Store

    var body: some View {
        HStack(spacing: 12) {
            Label("\(Int(store.doc.canvas.w)) × \(Int(store.doc.canvas.h))", systemImage: "rectangle.dashed")
            if let element = store.singleSelection {
                Text("\(element.type.label)  ·  \(Int(element.x)), \(Int(element.y))  ·  \(Int(element.w)) × \(Int(element.h))")
            } else if store.selection.count > 1 {
                Text("\(store.selection.count) selected")
            }
            Spacer()
            if let message = store.statusMessage {
                Text(message).foregroundStyle(Color.accentColor)
            }
            if store.panelPreview {
                Label("Panel preview", systemImage: "eye.square").foregroundStyle(PPColor.red.color)
            }
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(height: 24)
    }
}

// MARK: - Templates

struct TemplateChooser: View {
    @Environment(\.dismiss) private var dismiss
    let onPick: (Template) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Start from")
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 10)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 12)], spacing: 12) {
                ForEach(Template.allCases) { template in
                    Button {
                        onPick(template)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            TemplatePreview(template: template)
                            Text(template.title).font(.system(size: 12, weight: .semibold))
                            Text(template.subtitle)
                                .font(.caption2).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(height: 26, alignment: .top)
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)

            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 600)
    }
}

private struct TemplatePreview: View {
    let template: Template
    var body: some View {
        let doc = template.build()
        let scale = 152.0 / doc.canvas.w
        PosterView(doc: doc, scale: scale)
            .frame(width: doc.canvas.w * scale, height: doc.canvas.h * scale)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
    }
}

// MARK: - Focused values so menu commands reach the scene

struct StoreFocusKey: FocusedValueKey { typealias Value = Store }
struct TemplatesFocusKey: FocusedValueKey { typealias Value = Binding<Bool> }
struct PushFocusKey: FocusedValueKey { typealias Value = Binding<Bool> }

extension FocusedValues {
    var store: Store? {
        get { self[StoreFocusKey.self] }
        set { self[StoreFocusKey.self] = newValue }
    }
    var showTemplates: Binding<Bool>? {
        get { self[TemplatesFocusKey.self] }
        set { self[TemplatesFocusKey.self] = newValue }
    }
    var showPush: Binding<Bool>? {
        get { self[PushFocusKey.self] }
        set { self[PushFocusKey.self] = newValue }
    }
}

/// Without this the detail column's toolbar band starts a few points inside the sidebar
/// gap while the canvas below it doesn't, so the column tops don't line up. macOS 14 draws
/// the band flush already, and has no API for it.
private struct FlushToolbarBand: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            content
        }
    }
}

/// Puts the sidebar button against the sidebar's trailing edge. The flexible toolbar spacer
/// arrived in macOS 26; earlier systems keep the button beside the window buttons. While the
/// sidebar is collapsed its items would pile into an overflow menu, so they're left out.
private struct TrailingSidebarButton<Control: View>: ViewModifier {
    let button: Control
    let shown: Bool
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.toolbar {
                if shown {
                    ToolbarSpacer(.flexible)
                    ToolbarItem(placement: .primaryAction) { button }
                }
            }
        } else {
            content.toolbar {
                if shown {
                    ToolbarItem(placement: .primaryAction) { button }
                }
            }
        }
    }
}
