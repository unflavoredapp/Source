import SwiftUI
import UIKit
import ZIPFoundation

struct DeveloperToolSheet: View {
    @ObservedObject private var liveTheme = ThemeManager.shared   // re-read the accent live (auto-cycle) without rebuilding
    enum Mode { case strings, patchFunctions, dependencies, disassemble, analysis, injectData, cfgViewer }

    let mode: Mode
    let ipaURL: URL
    let appName: String
    let appBundleID: String
    let macho: MachOReport?
    let machoError: String?
    @Binding var patches: [BinaryPatch]
    @Binding var injectBlob: Data?
    @Binding var injectName: String
    var stageDylib: (URL) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var hits: [AVXScanHit] = []
    @State private var query = ""
    @State private var editHit: AVXScanHit?
    @State private var disasm: [DecodedInsn] = []
    @State private var disasmVA = ""
    @State private var catFilter = "all"
    @State private var showCFGViewer = false
    @State private var showPseudocodeViewer = false
    @State private var showDisassemblerBrowser = false
    @State private var showAnalysisCenter = false
    @State private var cfgFunction: UCFunction?
    @State private var cfgStatus: String?
    @State private var showCFGFind = false
    @State private var cfgFindQuery = ""
    @State private var showFunctionList = false
    @State private var functionListLoadProgress: Double = 0
    @State private var manifestLoadProgress: Double = 0
    /// The CFG floating toolbar starts collapsed to a single button — none of
    /// its actions (Functions included) are reachable until this is tapped.
    @State private var cfgToolbarExpanded = false
    @State private var cfgPicked = false   // true once the user actually chose a function/address — guards the "nothing picked, close" check
    @State private var functionListQuery = ""
    @State private var functionIndex: [(address: UInt64, name: String)] = []
    @State private var functionIndexState: FunctionIndexState = .idle
    @State private var showFunctionInfo = false
    @State private var autoShowInfoOnLoad = false
    @State private var cfgCallers: [(address: UInt64, name: String)] = []
    @State private var cfgCallersState: FunctionIndexState = .idle
    @State private var cfgRefStrings: [String] = []
    @State private var cfgRefSelectors: [String] = []
    @State private var cfgRefClasses: [String] = []
    @State private var symbolTable: [UInt64: String] = [:]
    @State private var importMap: [UInt64: String] = [:]
    @State private var objcClassList: [MachOTools.ObjCClassInfo] = []
    @State private var showObjCBrowser = false
    @State private var showAIHookCatalog = false
    @State private var objcBrowserQuery = ""
    @State private var selectedTweakMethods: Set<UInt64> = []
    @State private var showStringIndex = false
    @State private var stringIndexQuery = ""
    /// "Search / Edit Strings" pulled into the CFG toolbar — same `hits`/
    /// `loading`/`runScan()` the standalone Developer-card tool uses, just
    /// reachable without leaving the viewer. `stringSearchLoaded` guards
    /// against re-running the scan every time the sheet is reopened.
    @State private var showStringSearchTool = false
    @State private var stringSearchLoaded = false
    @State private var stringIndex: [(address: UInt64, name: String, refs: [String])] = []
    @State private var stringIndexState: FunctionIndexState = .idle
    @State private var stringIndexProgress: Double = 0
    @State private var patchPreview: PatchPreview?
    @State private var showCallGraph = false
    @State private var callGraphRoot: CallGraphNode?
    @State private var showGateFinder = false
    @State private var gateFinderState: FunctionIndexState = .idle
    @State private var gateFinderProgress: Double = 0
    @State private var gateCandidates: [GateCandidate] = []
    @State private var batchPatchPreview: BatchPatchPreview?
    @State private var showManifest = false
    @State private var manifestState: FunctionIndexState = .idle
    @State private var infoPlist: [String: Any] = [:]
    @State private var entitlements: [String: Any] = [:]
    enum FunctionIndexState: Equatable { case idle, loading, ready, empty }

    /// What kind of edge a call-graph node was reached by — drives both its
    /// color and whether it can be expanded further. `.direct` is a resolved
    /// `bl` into another real function; `.external` is a real, non-zero branch
    /// target that isn't covered by this binary's own LC_FUNCTION_STARTS
    /// (typically an imported/stub symbol); `.indirect` is a `blr` through a
    /// register, which has no static target at all.
    enum CallGraphEdgeKind { case root, direct, imported, external, indirect }
    enum CallGraphDirection { case callees, callers }

    /// One node in the interactive call graph. A reference type (not a
    /// `@State` value) on purpose: nodes are lazily, asynchronously filled in
    /// as the user expands them, and a class lets each row own its own
    /// loaded/loading flags without the whole tree re-rendering from the root.
    final class CallGraphNode: ObservableObject, Identifiable {
        let id = UUID()
        let address: UInt64
        let name: String
        let kind: CallGraphEdgeKind
        let depth: Int
        @Published var callees: [CallGraphNode] = []
        @Published var callers: [CallGraphNode] = []
        @Published var calleesLoaded = false
        @Published var callersLoaded = false
        @Published var isLoadingCallees = false
        @Published var isLoadingCallers = false
        init(address: UInt64, name: String, kind: CallGraphEdgeKind, depth: Int) {
            self.address = address; self.name = name; self.kind = kind; self.depth = depth
        }
    }

    /// What a NOP/RET patch would actually do, shown before it's queued: the
    /// real original instruction (decoded fresh from the real bytes at that
    /// file offset, not assumed), the real replacement bytes, and the exact
    /// file offset being written. No patch reaches `patches` without passing
    /// through this.
    struct PatchPreview: Identifiable {
        let id = UUID()
        let va: UInt64
        let fileOffset: Int
        let ret: Bool
        let originalBytes: [UInt8]
        let originalText: String
        let newBytes: [UInt8]
        let newText: String
    }

    /// Several `PatchPreview`s reviewed and queued together — e.g. every real
    /// caller of a function, NOP'd in one pass. Still one preview per site
    /// with its own real original/replacement bytes; this is just the
    /// confirm-all wrapper around the same single-patch flow.
    struct BatchPatchPreview: Identifiable {
        let id = UUID()
        let title: String
        let items: [PatchPreview]
    }

    /// A structural, instruction-level pattern found by `buildGateCandidates`:
    /// a value loaded from a real global address (via the same adrp+ldr pair
    /// `references(for:...)` already decodes) immediately tested by a
    /// conditional branch. This is reported as exactly what it is — a shape
    /// in the real decoded instructions — never as a claim about what the
    /// global or branch actually mean. Flagging it as a candidate, not a
    /// verdict, is the whole point: a human still has to look at it.
    struct GateCandidate: Identifiable {
        let id = UUID()
        let functionAddress: UInt64
        let functionName: String
        let loadAddress: UInt64
        let loadText: String
        let branchAddress: UInt64
        let branchText: String
        let globalVA: UInt64
        let globalLabel: String   // a resolved string at that address, or just its hex VA
    }

    private var blue: Color { liveTheme.accentColor }

    private var filtered: [AVXScanHit] {
        var out = hits
        if catFilter != "all" { out = out.filter { catOf($0) == catFilter } }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { out = out.filter { $0.string.localizedCaseInsensitiveContains(q) || $0.address.localizedCaseInsensitiveContains(q) } }
        return out
    }
    /// Map raw scanner category → chip bucket.
    private func catOf(_ h: AVXScanHit) -> String {
        switch h.category { case "premium": return "paywall"; default: return h.category }
    }

    var body: some View {
        Group {
            if mode == .cfgViewer {
                // UCDisasmViewController brings its own UINavigationController with a title
                // bar + Done/Share buttons already, so this mode skips the SwiftUI nav chrome
                // entirely instead of stacking a second bar on top of it.
                cfgDirectView
            } else {
                NavigationStack {
                    Group {
                        switch mode {
                        case .strings:        stringsView
                        case .patchFunctions: patchView
                        case .dependencies:   dependenciesView
                        case .disassemble:    disassembleView
                        case .analysis:       BinaryAnalysisView(ipaURL: ipaURL)
                        case .injectData:     injectDataView
                        case .cfgViewer:      EmptyView()   // handled above
                        }
                    }
                    .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
                    .modifier(StringSearchable(mode: mode, text: $query))
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if mode == .cfgViewer {
                // Load the real function table first, then go straight into the
                // CFG for the first function — no "pick a function" screen in the
                // way. Loading the index *before* calling openLocalCFG (instead of
                // racing them, which is what used to send people to a 800+ block
                // "__text CFG" wall) means functionBounds(containing:) has real
                // data to work with immediately, so the very first CFG shown is
                // already bounded to one real function, not the whole section.
                await loadFunctionIndex()
                cfgPicked = true
                await openLocalCFG()
            } else {
                await runScan()
            }
        }
        .sheet(item: $editHit) { hit in
            StringEditSheet(hit: hit, blue: blue) { patch in
                patches.removeAll { $0.fileOffset == patch.fileOffset }
                patches.append(patch)
                editHit = nil
            }
            .presentationDetents([.height(300)])
            .preferredColorScheme(.dark)
        }
        // These four were `.sheet(...)`, which on iOS is a non-fullscreen card:
        // the presenting screen's own nav bar ("Search / Edit Strings", etc.)
        // stayed visible peeking above it, and the sheet's own trailing edge
        // clipped its nav-bar buttons. `.fullScreenCover` covers the whole
        // screen, so there's exactly one nav bar and nothing gets cut off.
        .fullScreenCover(isPresented: $showCFGViewer) {
            if let cfgFunction {
                CFGViewerController(function: cfgFunction)
                    .ignoresSafeArea()
            } else {
                Color.black
            }
        }
        .fullScreenCover(isPresented: $showPseudocodeViewer) {
            if let cfgFunction {
                PseudocodeViewerController(function: cfgFunction)
                    .ignoresSafeArea()
            } else {
                Color.black
            }
        }
        .fullScreenCover(isPresented: $showAnalysisCenter) {
            if let cfgFunction {
                AnalysisCenterController(function: cfgFunction).ignoresSafeArea()
            } else { Color.black }
        }
        .fullScreenCover(isPresented: $showDisassemblerBrowser) {
            if let cfgFunction {
                DisassemblerBrowserController(function: cfgFunction)
                    .ignoresSafeArea()
            } else {
                Color.black
            }
        }
        .sheet(item: $patchPreview) { _ in patchPreviewSheet }
    }

    private var title: String {
        switch mode {
        case .strings: return "Search / Edit Strings"
        case .patchFunctions: return "Patch Functions"
        case .dependencies: return "Mach-O Dependencies"
        case .disassemble: return "Disassemble ARM64"
        case .analysis: return "Real Binary Analysis"
        case .injectData: return "Inject Data"
        case .cfgViewer: return "CFG Viewer"
        }
    }

    // MARK: CFG Viewer (direct — Capstone + UCDisassembler, no extra UI around it)

    private var cfgDirectView: some View {
        Group {
            if let cfgFunction {
                ZStack(alignment: .bottomTrailing) {
                    CFGViewerController(function: cfgFunction).ignoresSafeArea()
                    cfgFloatingToolbar
                }
            } else {
                ZStack(alignment: .topTrailing) {
                    VStack(spacing: 10) {
                        // This only shows while the auto-load is still in flight (or
                        // if it genuinely failed) — it's not asking you to pick
                        // anything. The old copy here ("Pick a function to build its
                        // CFG") was left over from before CFG auto-loaded and made it
                        // look like a function picker even though nothing here opens
                        // one anymore.
                        AirShareWatermark(size: 96)
                        ProgressView(value: functionListLoadProgress).tint(blue).frame(width: 180)
                        Text(cfgStatus?.isEmpty == false ? cfgStatus! : "Loading control flow graph…")
                            .font(.subheadline).foregroundStyle(Theme.text)
                            .multilineTextAlignment(.center).padding(.horizontal, 24)
                        Button("Browse Functions Instead") { showFunctionList = true }
                            .buttonStyle(.bordered).tint(blue).padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)

                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.white.opacity(0.75), Color.black.opacity(0.4))
                    }
                    .padding(16)
                }
                .ignoresSafeArea()
            }
        }
        .sheet(isPresented: $showCFGFind) { cfgFindSheet }
        .sheet(isPresented: $showFunctionList) {
            functionListSheet
                .onDisappear { if !cfgPicked { dismiss() } }   // closed without picking anything → nothing to show, close the tool
        }
        .sheet(isPresented: $showFunctionInfo) { functionInfoSheet }
        .sheet(isPresented: $showStringIndex) { stringIndexSheet }
        .sheet(isPresented: $showStringSearchTool) { stringSearchToolSheet }
        .sheet(isPresented: $showCallGraph) { callGraphSheet }
        .sheet(isPresented: $showObjCBrowser) { objcBrowserSheet }
        .sheet(isPresented: $showAIHookCatalog) { AIHookCatalogView() }
        .sheet(isPresented: $showGateFinder) { gateFinderSheet }
        .sheet(item: $batchPatchPreview) { b in batchPatchPreviewSheet(b) }
        .sheet(isPresented: $showManifest) { manifestSheet }
    }

    /// Bottom-floating panel over the CFG graph: switch tools without leaving
    /// the viewer, and jump straight to an address or a resolved call target.
    /// Two slim rows of icon-over-label buttons, each evenly filling its row's
    /// width — not a single crowded icon-only pill — so nothing overlaps or
    /// gets squeezed off the edge on a phone-width screen.
    /// Collapsed to a single round button by default — none of its actions
    /// (Functions included) are reachable until that button is tapped. Once
    /// expanded, every action is a single column of pills stacked on top of
    /// each other running up from the toggle, hugging the right edge.
    private var cfgFloatingToolbar: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if cfgToolbarExpanded {
                VStack(alignment: .trailing, spacing: 8) {
                    Menu {
                        Button { showDisassemblerBrowser = true } label: {
                            Label("Disassembler Browser", systemImage: "list.bullet.rectangle")
                        }
                        Button { showPseudocodeViewer = true } label: {
                            Label("Pseudocode", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                        Button { showAnalysisCenter = true } label: {
                            Label("Analysis Center", systemImage: "square.grid.3x3")
                        }
                    } label: {
                        cfgToolbarPill("square.grid.2x2", "More")
                    }

                    cfgToolbarRow("list.bullet.indent", "Functions") {
                        showFunctionList = true
                        if functionIndexState == .idle { Task { await loadFunctionIndex() } }
                    }
                    cfgToolbarRow("curlybraces", "Classes") {
                        showObjCBrowser = true
                        if functionIndexState == .idle { Task { await loadFunctionIndex() } }
                    }
                    cfgToolbarRow("info.circle", "Info") {
                        showFunctionInfo = true
                        if cfgCallersState == .idle, let f = cfgFunction { Task { await loadCallers(of: f.startAddress) } }
                    }
                    cfgToolbarRow("point.3.connected.trianglepath.dotted", "Call Graph") { openCallGraph() }
                    cfgToolbarRow("magnifyingglass", "Find") { showCFGFind = true }
                    cfgToolbarRow("text.magnifyingglass", "Strings") {
                        showStringIndex = true
                        if stringIndexState == .idle { Task { await buildStringIndex() } }
                    }
                    cfgToolbarRow("pencil.and.magnifyingglass", "Edit Strings") {
                        showStringSearchTool = true
                        if !stringSearchLoaded { Task { await runScan(); stringSearchLoaded = true } }
                    }
                    cfgToolbarRow("flag.badge.ellipsis", "Gates") {
                        showGateFinder = true
                        if gateFinderState == .idle { Task { await buildGateCandidates() } }
                    }
                    cfgToolbarRow("lock.shield", "Manifest") {
                        showManifest = true
                        if manifestState == .idle { Task { await loadManifest() } }
                    }
                    cfgToolbarRow("xmark.circle", "Close Viewer") { dismiss() }
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .opacity
                ))
            }

            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                    cfgToolbarExpanded.toggle()
                }
            } label: {
                // Points left ("pull the menu out") when collapsed, right
                // ("push it back out of the way") once expanded — a tab, not
                // an icon-only button, so it reads as something that slides
                // rather than something that just opens a menu over the graph.
                Image(systemName: cfgToolbarExpanded ? "chevron.right" : "chevron.left")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .background(blue, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            }
        }
        .padding(.trailing, 14)
        .padding(.bottom, 18)
    }

    /// One row in the expanded toolbar column: tapping it runs the action and
    /// collapses the menu back down, same as picking an item from any menu.
    private func cfgToolbarRow(_ systemImage: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                cfgToolbarExpanded = false
            }
        } label: {
            cfgToolbarPill(systemImage, label)
        }
    }

    /// The pill shape shared by every row and the "More" menu's own label —
    /// icon + text side by side, right-aligned so the column reads cleanly
    /// against the right edge of the screen.
    private func cfgToolbarPill(_ systemImage: String, _ label: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 13, weight: .semibold))
            Image(systemName: systemImage).font(.system(size: 15, weight: .semibold)).frame(width: 20)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
    }


    /// Resolved call targets in the current window (real Capstone bl/branch data,
    /// deduped by address) plus a raw "jump to address" fallback.
    private var cfgCallTargets: [(address: UInt64, label: String)] {
        guard let instrs = cfgFunction?.instructions else { return [] }
        var seen = Set<UInt64>()
        var out: [(UInt64, String)] = []
        for insn in instrs where insn.isCall && insn.branchTarget > 0 {
            guard seen.insert(insn.branchTarget).inserted else { continue }
            let label = insn.comment?.isEmpty == false ? insn.comment! : String(format: "0x%llx", insn.branchTarget)
            out.append((insn.branchTarget, label))
        }
        return out.sorted { $0.0 < $1.0 }
    }

    /// Calls in the current window that resolve to a real imported API — via
    /// `importMap`, the LC_DYSYMTAB indirect-symbol-table lookup built once in
    /// `loadFunctionIndex()` — rather than another function in this binary.
    private var cfgImportedCalls: [(address: UInt64, name: String)] {
        guard let instrs = cfgFunction?.instructions else { return [] }
        var seen = Set<UInt64>()
        var out: [(UInt64, String)] = []
        for insn in instrs where insn.isCall && insn.branchTarget > 0 {
            guard let name = importMap[insn.branchTarget], seen.insert(insn.branchTarget).inserted else { continue }
            out.append((insn.branchTarget, name))
        }
        return out.sorted { $0.0 < $1.0 }
    }

    private var cfgFindResults: [(address: UInt64, label: String)] {
        let q = cfgFindQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return cfgCallTargets }
        return cfgCallTargets.filter {
            $0.label.lowercased().contains(q) || String(format: "%llx", $0.address).contains(q)
        }
    }

    private var cfgFindSheet: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Address or symbol, e.g. 0x1000074a0", text: $cfgFindQuery)
                            .font(.system(size: 13, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Jump") { jumpToCFGFindEntry() }.foregroundStyle(blue)
                    }
                }.listRowBackground(Color(white: 0.08))
                Section {
                    if cfgFindResults.isEmpty {
                        Text("No resolved call targets match yet. Enter a VA above and tap Jump to re-center the CFG there.")
                            .font(.caption).foregroundStyle(Theme.subtle)
                    } else {
                        ForEach(cfgFindResults, id: \.address) { entry in
                            Button {
                                cfgFindQuery = String(format: "0x%llx", entry.address)
                                jumpToCFGFindEntry()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.label).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text)
                                        Text(String(format: "0x%llx", entry.address)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.subtle)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.forward.circle").foregroundStyle(blue)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Call targets in this window (\(cfgCallTargets.count))")
                }.listRowBackground(Color(white: 0.08))
            }
            .scrollContentBackground(.hidden).background(Color.black)
            .navigationTitle("Find").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { showCFGFind = false } } }
        }
        .preferredColorScheme(.dark)
    }

    private func jumpToCFGFindEntry() {
        let raw = cfgFindQuery.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "0x", with: "")
        guard !raw.isEmpty, UInt64(raw, radix: 16) != nil else { return }
        disasmVA = "0x\(raw)"
        cfgPicked = true
        autoShowInfoOnLoad = true
        cfgCallers = []; cfgCallersState = .idle; cfgRefStrings = []; cfgRefSelectors = []; cfgRefClasses = []
        showCFGFind = false
        showFunctionList = false
        cfgFunction = nil
        Task { await openLocalCFG() }
    }

    // MARK: Function list (LC_FUNCTION_STARTS + LC_SYMTAB — every real function entry in the binary)

    /// Builds the index once per sheet session. LC_FUNCTION_STARTS gives the real
    /// address of every function the linker recorded (not a prologue guess);
    /// LC_SYMTAB gives real names wherever the binary wasn't stripped of them.
    private func loadFunctionIndex() async {
        functionIndexState = .loading
        functionListLoadProgress = 0.1
        guard let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil) else {
            functionIndexState = .empty
            return
        }
        functionListLoadProgress = 0.35
        let starts = MachOTools.functionStarts(in: ctx.thin).sorted()
        guard !starts.isEmpty else {
            functionIndexState = .empty
            return
        }
        functionListLoadProgress = 0.55
        let symbols = MachOTools.symbolMap(in: ctx.thin)
        symbolTable = symbols   // cached for class-name resolution (see `references(for:...)`) — not just function names
        functionListLoadProgress = 0.7
        importMap = MachOTools.importStubMap(in: ctx.thin)   // real stub/symbol-pointer → imported-API-name map (see `calleesOf`)
        functionListLoadProgress = 0.85
        objcClassList = MachOTools.objcClasses(in: ctx.thin, segments: ctx.segments, sections: ctx.sections)   // real __objc_classlist walk — works even when LC_SYMTAB is stripped
        functionIndex = starts.map { addr in
            (address: addr, name: Self.displayName(forSymbol: symbols[addr], fallback: String(format: "sub_%llx", addr)))
        }
        functionListLoadProgress = 1.0
        functionIndexState = .ready
    }

    /// A real LC_SYMTAB symbol, labeled honestly rather than left looking like
    /// readable text when it isn't. Swift's name mangling produces names like
    /// `$s4Core...` that are technically real symbols but unreadable without a
    /// full demangler (which needs the Swift runtime/toolchain — not available
    /// here). Rather than either showing raw mangled noise with no context or
    /// pretending to demangle it, this just flags it plainly as Swift so
    /// nobody mistakes `$s4Core...` for a meaningless/corrupt name.
    nonisolated private static func displayName(forSymbol symbol: String?, fallback: String) -> String {
        guard let symbol, !symbol.isEmpty else { return fallback }
        let swiftPrefixes = ["_$s", "$s", "_$S", "$S", "_T0", "$T0"]
        if swiftPrefixes.contains(where: symbol.hasPrefix) {
            return "Swift: \(symbol)"
        }
        return symbol
    }

    /// Which real function (per LC_FUNCTION_STARTS) an address falls inside, and
    /// where that function ends (the next function's start). Binary search over
    /// `functionIndex`, which `loadFunctionIndex` builds in ascending order.
    private func functionBounds(containing va: UInt64) -> (start: UInt64, end: UInt64, name: String)? {
        guard !functionIndex.isEmpty else { return nil }
        var lo = 0, hi = functionIndex.count - 1, idx = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if functionIndex[mid].address <= va { idx = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        guard idx >= 0 else { return nil }
        let start = functionIndex[idx].address
        let end = idx + 1 < functionIndex.count ? functionIndex[idx + 1].address : start + 64 * 1024
        guard va < end else { return nil }
        return (start, end, functionIndex[idx].name)
    }

    /// Real callers of `target` — found by scanning __TEXT,__text for ARM64 `BL`
    /// instructions (opcode bits [31:26] == 0b100101) and decoding each one's
    /// signed, word-scaled 26-bit branch immediate directly from the raw machine
    /// code. Not inferred from any single function's Capstone window — every hit
    /// here is an actual `bl` encoded in the binary that resolves to this address.
    /// Every real `bl` instruction's own address in __TEXT,__text whose
    /// signed, word-scaled 26-bit branch immediate resolves to `target` —
    /// decoded directly from the raw machine code (opcode bits [31:26] ==
    /// 0b100101). These are exact call-SITE addresses, not the functions
    /// they sit inside — needed as-is for batch-patching every real caller,
    /// and aggregated by containing function for the Function Info /
    /// Call Graph "called from" views (see `scanCallers`).
    private func scanCallerSites(of target: UInt64) async -> [UInt64] {
        guard let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil),
              let text = MachOTools.textSection(ctx.sections, in: ctx.thin) else { return [] }
        let data = text.data
        let base = text.vmaddr
        var hitAddrs: [UInt64] = []
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let count = raw.count / 4
            for i in 0..<count {
                let word = raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
                guard (word & 0xFC00_0000) == 0x9400_0000 else { continue }   // BL <imm26>
                let raw26 = word & 0x03FF_FFFF
                let signBit: UInt32 = 0x0200_0000
                let imm26 = Int32(bitPattern: (raw26 ^ signBit) &- signBit)   // sign-extend the 26-bit field
                let instrAddr = base + UInt64(i * 4)
                let target64 = Int64(bitPattern: instrAddr) + Int64(imm26) * 4
                guard target64 >= 0, UInt64(target64) == target else { continue }
                hitAddrs.append(instrAddr)
            }
        }
        return hitAddrs.sorted()
    }

    /// Real callers of `target`, grouped by the real function each call site
    /// sits inside (see `scanCallerSites` for the exact per-site addresses).
    /// Pulled out as a pure function (no state writes) so both the Function
    /// Info screen and the per-node Call Graph lookups can share it.
    private func scanCallers(of target: UInt64) async -> [(address: UInt64, name: String, count: Int)] {
        let hitAddrs = await scanCallerSites(of: target)
        var byFunction: [UInt64: (name: String, count: Int)] = [:]
        for addr in hitAddrs {
            guard let b = functionBounds(containing: addr) else { continue }
            let prior = byFunction[b.start] ?? (b.name, 0)
            byFunction[b.start] = (prior.name, prior.count + 1)
        }
        return byFunction.map { start, v in (address: start, name: v.name, count: v.count) }.sorted { $0.address < $1.address }
    }

    private func loadCallers(of target: UInt64) async {
        cfgCallersState = .loading
        let results = await scanCallers(of: target)
        cfgCallers = results.map { (address: $0.address, name: $0.count > 1 ? "\($0.name) (\($0.count)×)" : $0.name) }
        cfgCallersState = cfgCallers.isEmpty ? .empty : .ready
    }

    /// Real direct callees of the function starting at (or containing) `addr` —
    /// found the same way the CFG viewer decodes any function: a bounded
    /// Capstone decode of that function's own real LC_FUNCTION_STARTS window.
    /// Each call instruction is classified by what its target actually is:
    /// `.direct` when the branch target lands exactly on another known
    /// function's real start address; `.external` when it's a real, non-zero
    /// branch target that doesn't match any LC_FUNCTION_STARTS entry (typically
    /// a stub/trampoline for a symbol imported from outside this binary); and
    /// `.indirect` when there's no static target at all (`blr` through a
    /// register) — nothing about that target is guessed, it's just reported as
    /// unresolvable, which is the honest answer.
    private func calleesOf(_ addr: UInt64) async -> [(address: UInt64, name: String, kind: CallGraphEdgeKind)] {
        guard let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil),
              let text = MachOTools.textSection(ctx.sections, in: ctx.thin),
              let bounds = functionBounds(containing: addr) else { return [] }
        let delta = Int(bounds.start - text.vmaddr)
        guard delta >= 0, delta < text.data.count else { return [] }
        let cap = min(Int(bounds.end - bounds.start), max(0, text.data.count - delta))
        guard cap >= 4 else { return [] }
        let window = text.data.subdata(in: delta ..< delta + cap)
        guard let result = UCDisassembler.sharedInstance().disassembleData(window, baseAddress: bounds.start) else { return [] }
        var seenDirect = Set<UInt64>()
        var out: [(UInt64, String, CallGraphEdgeKind)] = []
        for insn in result.instructions where insn.isCall {
            if insn.branchTarget == 0 {
                out.append((insn.address, "indirect call (\(insn.mnemonic)) @ 0x\(String(insn.address, radix: 16))", .indirect))
                continue
            }
            guard seenDirect.insert(insn.branchTarget).inserted else { continue }
            if let b = functionBounds(containing: insn.branchTarget), b.start == insn.branchTarget {
                out.append((insn.branchTarget, b.name, .direct))
            } else if let imported = importMap[insn.branchTarget] {
                // A real imported API, resolved via LC_DYSYMTAB's indirect
                // symbol table (see `MachOTools.importStubMap`) — not a guess,
                // the same lookup `otool -I` does.
                out.append((insn.branchTarget, imported, .imported))
            } else {
                out.append((insn.branchTarget, String(format: "sub_%llx (unresolved target)", insn.branchTarget), .external))
            }
        }
        return out
    }

    // MARK: Interactive call graph
    //
    // Reuses `scanCallers`/`calleesOf` — both already real, already-built data
    // sources — to let the user expand outward from any function, in either
    // direction, up to 3 levels deep. Tapping a resolved node's row jumps the
    // CFG viewer straight to it; the expand chevron (separate gesture target)
    // lazily loads that node's own callers/callees on first open, so nothing
    // beyond the root is scanned until the user actually asks to see it.

    private func loadCallees(for node: CallGraphNode) async {
        guard !node.calleesLoaded, node.depth < 3, node.kind == .direct || node.kind == .root else { return }
        node.isLoadingCallees = true
        let items = await calleesOf(node.address)
        node.callees = items.map { CallGraphNode(address: $0.address, name: $0.name, kind: $0.kind, depth: node.depth + 1) }
        node.calleesLoaded = true
        node.isLoadingCallees = false
    }

    private func loadCallers(for node: CallGraphNode) async {
        guard !node.callersLoaded, node.depth < 3, node.kind == .direct || node.kind == .root else { return }
        node.isLoadingCallers = true
        let items = await scanCallers(of: node.address)
        node.callers = items.map {
            CallGraphNode(address: $0.address, name: $0.count > 1 ? "\($0.name) (\($0.count)×)" : $0.name, kind: .direct, depth: node.depth + 1)
        }
        node.callersLoaded = true
        node.isLoadingCallers = false
    }

    private func openCallGraph() {
        guard let fn = cfgFunction else { return }
        let node = CallGraphNode(address: fn.startAddress, name: fn.name, kind: .root, depth: 0)
        callGraphRoot = node
        showCallGraph = true
        Task {
            await loadCallees(for: node)
            await loadCallers(for: node)
        }
    }

    /// Jumps the CFG viewer to a call-graph node the user tapped. Only
    /// `.direct`/`.root` nodes carry a real function address to jump to —
    /// `.external`/`.indirect` nodes are reported honestly as having nothing
    /// to open rather than guessing a destination.
    private func jumpCallGraph(to addr: UInt64, kind: CallGraphEdgeKind) {
        guard kind == .direct || kind == .root else {
            switch kind {
            case .indirect:
                cfgStatus = "This is an indirect call through a register — there's no static target to open."
            case .imported:
                cfgStatus = "This resolves to a real imported API, but its implementation lives outside this binary — there's no local function body to open."
            default:
                cfgStatus = "This branch target isn't covered by this binary's LC_FUNCTION_STARTS, so there's no known function to open."
            }
            return
        }
        disasmVA = String(format: "0x%llx", addr)
        cfgPicked = true
        autoShowInfoOnLoad = false
        showCallGraph = false
        cfgCallers = []; cfgCallersState = .idle; cfgRefStrings = []; cfgRefSelectors = []; cfgRefClasses = []
        Task { await openLocalCFG() }
    }

    // MARK: Static reference resolution (strings + ObjC selectors)
    //
    // The disassembler's OWN `findStringReference:`/`findObjcClassRef:` only
    // resolve when the target binary is actually mapped live into THIS app's
    // process (they call `vm_read_overwrite(mach_task_self(), …)`), which is
    // never true for a foreign decrypted IPA just sitting on disk — so reading
    // `insn.comment` for those here would silently show nothing, every time.
    // This re-implements the same adrp+ldr/add address-computation pattern —
    // faithfully, same instruction shapes, same lookahead — but reads the
    // decoded operands Capstone already gave us (no live memory needed) and
    // resolves the final address from the real on-disk bytes via MachOTools.

    /// Every `adrp` in `instrs` paired with the `ldr`/`add` that completes its
    /// address computation, resolved to the real target address each pair
    /// computes. Pure instruction-stream analysis — no I/O.
    nonisolated private static func adrpTargets(in instrs: [UCDisasmInstruction]) -> [UInt64] {
        var out: [UInt64] = []
        for i in 0..<instrs.count {
            let insn = instrs[i]
            guard insn.mnemonic.lowercased() == "adrp",
                  insn.operandList.count >= 2,
                  insn.operandList[0].type == .register,
                  insn.operandList[1].type == .immediate else { continue }
            let destReg = insn.operandList[0].registerName
            let pageBase = (insn.address & ~UInt64(0xFFF)) &+ insn.operandList[1].immediateValue
            let upper = min(i + 11, instrs.count)
            for j in (i + 1)..<upper {
                let next = instrs[j]
                let m = next.mnemonic.lowercased()
                if m == "ldr", next.operandList.count >= 2,
                   next.operandList[1].type == .memory,
                   next.operandList[1].memoryBaseReg == destReg {
                    out.append(pageBase &+ UInt64(bitPattern: next.operandList[1].memoryOffset))
                    break
                }
                if m == "add", next.operandList.count >= 3,
                   next.operandList[1].type == .register, next.operandList[1].registerName == destReg,
                   next.operandList[2].type == .immediate {
                    out.append(pageBase &+ next.operandList[2].immediateValue)
                    break
                }
            }
        }
        return out
    }

    /// Every `adrp`+`ldr` pair that loads an actual VALUE from a global
    /// address into a register (as opposed to `adrp`+`add`, which just
    /// computes an address) — returning the instruction index of that load,
    /// which register now holds the loaded value, and the real global
    /// address it was loaded from. Pure instruction-stream analysis, same
    /// lookahead window as `adrpTargets`; used by `buildGateCandidates` to
    /// find a load immediately followed by a test of that same register.
    nonisolated private static func globalLoadTargets(in instrs: [UCDisasmInstruction]) -> [(loadIndex: Int, reg: String, globalVA: UInt64)] {
        var out: [(Int, String, UInt64)] = []
        for i in 0..<instrs.count {
            let insn = instrs[i]
            guard insn.mnemonic.lowercased() == "adrp",
                  insn.operandList.count >= 2,
                  insn.operandList[0].type == .register,
                  insn.operandList[1].type == .immediate else { continue }
            let destReg = insn.operandList[0].registerName
            let pageBase = (insn.address & ~UInt64(0xFFF)) &+ insn.operandList[1].immediateValue
            let upper = min(i + 11, instrs.count)
            for j in (i + 1)..<upper {
                let next = instrs[j]
                guard next.mnemonic.lowercased() == "ldr",
                      next.operandList.count >= 2,
                      next.operandList[0].type == .register,
                      next.operandList[1].type == .memory,
                      next.operandList[1].memoryBaseReg == destReg else { continue }
                let globalVA = pageBase &+ UInt64(bitPattern: next.operandList[1].memoryOffset)
                out.append((j, next.operandList[0].registerName, globalVA))
                break
            }
        }
        return out
    }

    /// Resolves a computed address to real text: tries it directly as a
    /// printable C string first (the common case for literal strings), then
    /// falls back to one pointer dereference through the file (the common
    /// case for a GOT-style slot like an ObjC selref) and tries that address
    /// too. Either path only returns something when real, validated bytes are
    /// actually there — no ObjC runtime struct layout is assumed or guessed.
    private func resolveReference(at va: UInt64, thin: Data, segments: [MachOTools.Segment]) -> String? {
        if let s = MachOTools.cString(in: thin, segments: segments, at: va) { return s }
        if let ptr = MachOTools.pointer(in: thin, segments: segments, at: va),
           let s = MachOTools.cString(in: thin, segments: segments, at: ptr) { return s }
        return nil
    }

    /// Resolves an `__objc_classrefs` slot to the real class name it points
    /// to, with zero struct-layout guessing: a classref slot holds a pointer
    /// to a `class_t` struct, and for any class actually DEFINED in this
    /// binary, LC_SYMTAB already exports a `_OBJC_CLASS_$_<Name>` (or
    /// `_OBJC_METACLASS_$_<Name>`) symbol whose address is exactly that same
    /// `class_t` pointer — so one pointer dereference plus a lookup in the
    /// already-built `symbolTable` gives the real name, straight from the
    /// linker's own symbol table. Classes imported from elsewhere (not
    /// defined here) have no such local symbol and are left unresolved
    /// rather than guessed at.
    private func resolveClassRef(at va: UInt64, thin: Data, segments: [MachOTools.Segment]) -> String? {
        guard let classT = MachOTools.pointer(in: thin, segments: segments, at: va),
              let sym = symbolTable[classT] else { return nil }
        if sym.hasPrefix("_OBJC_METACLASS_$_") { return sym.replacingOccurrences(of: "_OBJC_METACLASS_$_", with: "") + " (metaclass)" }
        if sym.hasPrefix("_OBJC_CLASS_$_") { return sym.replacingOccurrences(of: "_OBJC_CLASS_$_", with: "") }
        return nil
    }

    /// Splits resolved references into plain strings, ObjC selectors, and ObjC
    /// class names, using the real section the computed address falls in:
    /// `__objc_selrefs` entries are ABI-guaranteed to point straight at a
    /// selector name, so a resolved hit there is labeled a selector;
    /// `__objc_classrefs` entries are resolved via `resolveClassRef`; anything
    /// else that resolves to printable text is a string.
    private func references(for instrs: [UCDisasmInstruction], thin: Data, sections: [MachOTools.Section], segments: [MachOTools.Segment]) -> (strings: [String], selectors: [String], classes: [String]) {
        var strings: [String] = [], selectors: [String] = [], classes: [String] = []
        var seenS = Set<String>(), seenSel = Set<String>(), seenC = Set<String>()
        for va in Self.adrpTargets(in: instrs) {
            let inSelRefs = sections.contains { $0.name == "__objc_selrefs" && va >= $0.addr && va < $0.addr + $0.size }
            let inClassRefs = sections.contains { $0.name == "__objc_classrefs" && va >= $0.addr && va < $0.addr + $0.size }
            if inClassRefs {
                if let cls = resolveClassRef(at: va, thin: thin, segments: segments), seenC.insert(cls).inserted {
                    classes.append(cls)
                }
                continue
            }
            guard let resolved = resolveReference(at: va, thin: thin, segments: segments) else { continue }
            if inSelRefs {
                if seenSel.insert(resolved).inserted { selectors.append(resolved) }
            } else {
                if seenS.insert(resolved).inserted { strings.append(resolved) }
            }
            if strings.count + selectors.count + classes.count >= 24 { break }
        }
        return (strings, selectors, classes)
    }

    // MARK: String/selector search across every real function

    /// Decodes every function in `functionIndex` (bounded to its own real size,
    /// same as the CFG viewer) just far enough to pull its real references —
    /// building a searchable "which function touches X" index. Real work, not
    /// a shortcut: every entry here comes from an actual Capstone decode of
    /// that function's own bytes, same as opening it in the CFG viewer would.
    private func buildStringIndex() async {
        guard stringIndexState != .loading else { return }
        stringIndexState = .loading
        stringIndexProgress = 0
        if functionIndex.isEmpty { await loadFunctionIndex() }
        guard let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil),
              let text = MachOTools.textSection(ctx.sections, in: ctx.thin),
              !functionIndex.isEmpty else {
            stringIndexState = .empty
            return
        }
        var out: [(address: UInt64, name: String, refs: [String])] = []
        let total = functionIndex.count
        for (i, fn) in functionIndex.enumerated() {
            guard fn.address >= text.vmaddr, fn.address < text.vmaddr + UInt64(text.data.count) else { continue }
            let end = i + 1 < functionIndex.count ? functionIndex[i + 1].address : fn.address + 4096
            let delta = Int(fn.address - text.vmaddr)
            let cap = min(Int(end - fn.address), max(0, text.data.count - delta))
            if cap >= 4 {
                let window = text.data.subdata(in: delta ..< delta + cap)
                if let result = UCDisassembler.sharedInstance().disassembleData(window, baseAddress: fn.address) {
                    let refs = references(for: result.instructions, thin: ctx.thin, sections: ctx.sections, segments: ctx.segments)
                    let all = refs.strings + refs.selectors.map { "@selector(\($0))" } + refs.classes.map { "class \($0)" }
                    if !all.isEmpty { out.append((fn.address, fn.name, all)) }
                }
            }
            if i % 20 == 0 {
                stringIndexProgress = Double(i) / Double(max(total, 1))
                await Task.yield()
            }
        }
        stringIndex = out
        stringIndexProgress = 1
        stringIndexState = stringIndex.isEmpty ? .empty : .ready
    }

    // MARK: Candidate gate-check finder
    //
    // Scans every real function for one specific, mechanical instruction
    // shape: a value loaded from a global address, tested by a conditional
    // branch within a few instructions. That shape is common for feature
    // flags and premium/paywall checks, but it's also just... an if
    // statement reading a global — this reports the structural match only,
    // never a claim about what the global or the branch mean. It's a list
    // of places to go look, not a verdict.

    /// Looks for a conditional test of the exact register a global load just
    /// filled, within a short window after the load — either a direct
    /// `cbz`/`cbnz`/`tbz`/`tbnz` on that register, or a `cmp`/`tst` on it
    /// immediately followed by a conditional branch reading those flags.
    private func gateCandidatesInFunction(instrs: [UCDisasmInstruction], functionAddress: UInt64, functionName: String, thin: Data, segments: [MachOTools.Segment]) -> [GateCandidate] {
        var out: [GateCandidate] = []
        for (loadIndex, reg, globalVA) in Self.globalLoadTargets(in: instrs) {
            let loadInsn = instrs[loadIndex]
            let upper = min(loadIndex + 6, instrs.count)
            var matched = false
            for k in (loadIndex + 1)..<upper where !matched {
                let insn = instrs[k]
                let m = insn.mnemonic.lowercased()
                let testsReg = insn.operandList.first?.type == .register && insn.operandList.first?.registerName == reg
                if testsReg, m == "cbz" || m == "cbnz" || m == "tbz" || m == "tbnz" {
                    out.append(makeGateCandidate(functionAddress: functionAddress, functionName: functionName, load: loadInsn, branch: insn, globalVA: globalVA, thin: thin, segments: segments))
                    matched = true
                    break
                }
                if testsReg, m == "cmp" || m == "tst" {
                    let branchUpper = min(k + 3, instrs.count)
                    for k2 in (k + 1)..<branchUpper where instrs[k2].isConditionalBranch {
                        out.append(makeGateCandidate(functionAddress: functionAddress, functionName: functionName, load: loadInsn, branch: instrs[k2], globalVA: globalVA, thin: thin, segments: segments))
                        matched = true
                        break
                    }
                    break   // flags consumed by the first branch after the compare either way
                }
                // the loaded value stopped being live once something else wrote to the same register
                if testsReg { break }
            }
        }
        return out
    }

    private func makeGateCandidate(functionAddress: UInt64, functionName: String, load: UCDisasmInstruction, branch: UCDisasmInstruction, globalVA: UInt64, thin: Data, segments: [MachOTools.Segment]) -> GateCandidate {
        let label = resolveReference(at: globalVA, thin: thin, segments: segments).map { "\"\($0)\"" } ?? String(format: "0x%llx", globalVA)
        return GateCandidate(functionAddress: functionAddress, functionName: functionName, loadAddress: load.address, loadText: load.fullText, branchAddress: branch.address, branchText: branch.fullText, globalVA: globalVA, globalLabel: label)
    }

    private func buildGateCandidates() async {
        guard gateFinderState != .loading else { return }
        gateFinderState = .loading
        gateFinderProgress = 0
        if functionIndex.isEmpty { await loadFunctionIndex() }
        guard let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil),
              let text = MachOTools.textSection(ctx.sections, in: ctx.thin),
              !functionIndex.isEmpty else {
            gateFinderState = .empty
            return
        }
        var out: [GateCandidate] = []
        let total = functionIndex.count
        for (i, fn) in functionIndex.enumerated() {
            guard fn.address >= text.vmaddr, fn.address < text.vmaddr + UInt64(text.data.count) else { continue }
            let end = i + 1 < functionIndex.count ? functionIndex[i + 1].address : fn.address + 4096
            let delta = Int(fn.address - text.vmaddr)
            let cap = min(Int(end - fn.address), max(0, text.data.count - delta))
            if cap >= 4 {
                let window = text.data.subdata(in: delta ..< delta + cap)
                if let result = UCDisassembler.sharedInstance().disassembleData(window, baseAddress: fn.address) {
                    out.append(contentsOf: gateCandidatesInFunction(instrs: result.instructions, functionAddress: fn.address, functionName: fn.name, thin: ctx.thin, segments: ctx.segments))
                }
            }
            if i % 20 == 0 {
                gateFinderProgress = Double(i) / Double(max(total, 1))
                await Task.yield()
            }
        }
        gateCandidates = out
        gateFinderProgress = 1
        gateFinderState = gateCandidates.isEmpty ? .empty : .ready
    }

    private var stringIndexResults: [(address: UInt64, name: String, refs: [String])] {
        let q = stringIndexQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return stringIndex }
        return stringIndex.compactMap { entry in
            let matched = entry.refs.filter { $0.lowercased().contains(q) }
            if !matched.isEmpty { return (entry.address, entry.name, matched) }
            if entry.name.lowercased().contains(q) { return entry }
            return nil
        }
    }

    private var stringIndexSheet: some View {
        NavigationStack {
            Group {
                switch stringIndexState {
                case .idle, .loading:
                    VStack(spacing: 18) {
                        AirShareWatermark(size: 96)
                        VStack(spacing: 10) {
                            ProgressView(value: stringIndexProgress).tint(blue).frame(width: 180)
                            Text("Decoding every function for real string/selector refs… \(Int(stringIndexProgress * 100))%")
                                .font(.caption).foregroundStyle(Theme.subtle)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .empty:
                    VStack(spacing: 8) {
                        Image(systemName: "text.magnifyingglass").font(.largeTitle).foregroundStyle(Theme.subtle)
                        Text("No resolvable string or selector references found.").font(.subheadline).foregroundStyle(Theme.text)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready:
                    List {
                        Section {
                            ForEach(stringIndexResults, id: \.address) { entry in
                                HStack {
                                    Button {
                                        disasmVA = String(format: "0x%llx", entry.address)
                                        cfgPicked = true
                                        autoShowInfoOnLoad = true
                                        cfgCallers = []; cfgCallersState = .idle; cfgRefStrings = []; cfgRefSelectors = []; cfgRefClasses = []
                                        showStringIndex = false
                                        Task { await openLocalCFG() }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(entry.name).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1)
                                            Text(entry.refs.prefix(3).map { "\"\($0)\"" }.joined(separator: "  "))
                                                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.subtle).lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    // Jump straight into the Call Graph centered on this function —
                                    // same real caller/callee scan Call Graph always uses, just
                                    // skipping the extra "open CFG, then open Call Graph" hop.
                                    Button {
                                        disasmVA = String(format: "0x%llx", entry.address)
                                        cfgPicked = true
                                        autoShowInfoOnLoad = false
                                        cfgCallers = []; cfgCallersState = .idle; cfgRefStrings = []; cfgRefSelectors = []; cfgRefClasses = []
                                        showStringIndex = false
                                        Task {
                                            await openLocalCFG()
                                            openCallGraph()
                                        }
                                    } label: {
                                        Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(blue)
                                    }.buttonStyle(.plain)
                                }
                            }
                        } header: {
                            Text("\(stringIndexResults.count) of \(stringIndex.count) functions with real references")
                        } footer: {
                            Text("Tap a row to open its CFG; tap the graph icon to jump straight into the Call Graph for that function instead.")
                        }.listRowBackground(Color(white: 0.08))
                    }
                    .scrollContentBackground(.hidden).background(Color.black)
                    .searchable(text: $stringIndexQuery, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search strings or selectors")
                }
            }
            .background(Color.black)
            .navigationTitle("String Search").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { showStringIndex = false } } }
        }
        .preferredColorScheme(.dark)
    }

    /// The full editable-strings tool (category chips, search, tap-to-edit —
    /// the same `stringsView` the standalone "Search / Edit Strings"
    /// Developer-card entry uses) surfaced from inside the CFG toolbar, so
    /// it's reachable without closing the viewer first.
    private var stringSearchToolSheet: some View {
        NavigationStack {
            Group {
                if loading {
                    VStack(spacing: 18) {
                        AirShareWatermark(size: 96)
                        VStack(spacing: 10) {
                            ProgressView(value: 0.5).tint(blue).frame(width: 180)
                            Text("Scanning binary for editable strings…").font(.caption).foregroundStyle(Theme.subtle)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    stringsView
                }
            }
            .background(Color.black)
            .navigationTitle("Search / Edit Strings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { showStringSearchTool = false } } }
            .modifier(StringSearchable(mode: .strings, text: $query))
        }
        .preferredColorScheme(.dark)
    }

    private var gateFinderSheet: some View {
        NavigationStack {
            Group {
                switch gateFinderState {
                case .idle, .loading:
                    VStack(spacing: 18) {
                        AirShareWatermark(size: 96)
                        VStack(spacing: 10) {
                            ProgressView(value: gateFinderProgress).tint(blue).frame(width: 180)
                            Text("Scanning every function for load+test patterns… \(Int(gateFinderProgress * 100))%")
                                .font(.caption).foregroundStyle(Theme.subtle)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .empty:
                    VStack(spacing: 8) {
                        Image(systemName: "flag.slash").font(.largeTitle).foregroundStyle(Theme.subtle)
                        Text("No global-load-then-branch patterns found.").font(.subheadline).foregroundStyle(Theme.text)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready:
                    List {
                        Section {
                            ForEach(gateCandidates) { c in
                                Button {
                                    disasmVA = String(format: "0x%llx", c.functionAddress)
                                    cfgPicked = true
                                    autoShowInfoOnLoad = true
                                    cfgCallers = []; cfgCallersState = .idle; cfgRefStrings = []; cfgRefSelectors = []; cfgRefClasses = []
                                    showGateFinder = false
                                    Task { await openLocalCFG() }
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack {
                                            Text(c.functionName).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1)
                                            Spacer()
                                            Image(systemName: "arrow.forward.circle").foregroundStyle(blue)
                                        }
                                        Text("load: \(c.loadText)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.subtle).lineLimit(1)
                                        Text("test: \(c.branchText)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.subtle).lineLimit(1)
                                        Text("global: \(c.globalLabel)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.orange).lineLimit(1)
                                    }
                                }
                            }
                        } header: {
                            Text("\(gateCandidates.count) candidates")
                        } footer: {
                            Text("Heuristic, not a verdict: every row is a real load from a global address immediately tested by a real conditional branch, decoded straight from Capstone. It does not know — and isn't claiming — what that global or branch actually controls. Review the real instructions shown before touching anything.")
                        }.listRowBackground(Color(white: 0.08))
                    }
                    .scrollContentBackground(.hidden).background(Color.black)
                }
            }
            .background(Color.black)
            .navigationTitle("Candidate Gate Checks").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { showGateFinder = false } } }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Info.plist & entitlements, with a real literal cross-reference
    //
    // Entitlements come straight from this binary's own LC_CODE_SIGNATURE
    // (see `MachOTools.entitlementsPlist`) — present on any signed IPA, not
    // just ones that still carry embedded.mobileprovision. Info.plist comes
    // from the real file inside Payload/*.app. There is no attempt here to
    // claim "this entitlement enables that API" — Apple doesn't publish a
    // machine-readable version of that mapping, and guessing one would be
    // exactly the kind of fake output this tool avoids. What IS real and
    // checkable: whether a plist/entitlement value also appears, verbatim,
    // as a string this binary's own code references — a literal match
    // against the already-built String Search index, nothing inferred.

    private func loadManifest() async {
        manifestState = .loading
        manifestLoadProgress = 0.12
        guard let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil) else {
            manifestState = .empty
            return
        }
        manifestLoadProgress = 0.55
        entitlements = MachOTools.entitlementsPlist(in: ctx.thin) ?? [:]
        if let plistData = await LocalBinaryScanner.bundleFile(named: "Info.plist", ipaURL: ipaURL),
           let plist = (try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)) as? [String: Any] {
            infoPlist = plist
        } else {
            infoPlist = [:]
        }
        manifestLoadProgress = 1.0
        manifestState = (infoPlist.isEmpty && entitlements.isEmpty) ? .empty : .ready
    }

    /// Flattens a plist dict/array into (key, value) rows for display —
    /// only leaf values are shown as their own row, nested dicts recurse
    /// with a dotted key path.
    private func flattenedManifestPairs(_ dict: [String: Any], prefix: String = "") -> [(key: String, value: String)] {
        var out: [(String, String)] = []
        for (k, v) in dict.sorted(by: { $0.key < $1.key }) {
            let fullKey = prefix.isEmpty ? k : "\(prefix).\(k)"
            if let sub = v as? [String: Any] {
                out.append(contentsOf: flattenedManifestPairs(sub, prefix: fullKey))
            } else if let arr = v as? [Any] {
                for (i, item) in arr.enumerated() {
                    out.append(("\(fullKey)[\(i)]", (item as? String) ?? "\(item)"))
                }
            } else {
                out.append((fullKey, "\(v)"))
            }
        }
        return out
    }

    /// Real, literal string-match cross-reference: does this plist/entitlement
    /// value also show up, byte-for-byte, in a real function's resolved
    /// string/selector/class references (the index String Search already
    /// built)? No semantic mapping, no guessing — an exact match or nothing.
    private func manifestCrossRefs(for value: String) -> [(address: UInt64, name: String)] {
        guard value.count >= 3 else { return [] }
        return stringIndex.filter { $0.refs.contains(value) }.map { ($0.address, $0.name) }
    }

    private func manifestRow(_ pair: (key: String, value: String)) -> some View {
        let refs = manifestCrossRefs(for: pair.value)
        return VStack(alignment: .leading, spacing: 3) {
            Text(pair.key).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1)
            Text(pair.value).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.subtle).lineLimit(2)
            if !refs.isEmpty {
                Text("also referenced verbatim in: \(refs.map { $0.name }.joined(separator: ", "))")
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.orange).lineLimit(2)
            }
        }
    }

    private var manifestSheet: some View {
        NavigationStack {
            Group {
                switch manifestState {
                case .idle, .loading:
                    VStack(spacing: 18) {
                        AirShareWatermark(size: 96)
                        VStack(spacing: 10) {
                            ProgressView(value: manifestLoadProgress).tint(blue).frame(width: 180)
                            Text("Reading Info.plist + LC_CODE_SIGNATURE entitlements…").font(.caption).foregroundStyle(Theme.subtle)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .empty:
                    VStack(spacing: 8) {
                        Image(systemName: "lock.slash").font(.largeTitle).foregroundStyle(Theme.subtle)
                        Text("No Info.plist or entitlements found.").font(.subheadline).foregroundStyle(Theme.text)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready:
                    List {
                        if stringIndexState != .ready {
                            Section {
                                Button {
                                    Task { await buildStringIndex() }
                                } label: {
                                    Label(
                                        stringIndexState == .loading ? "Building cross-reference index… \(Int(stringIndexProgress * 100))%" : "Build cross-reference index",
                                        systemImage: "arrow.triangle.2.circlepath"
                                    )
                                }.disabled(stringIndexState == .loading)
                            } footer: {
                                Text("Builds the same real per-function string index String Search uses, so rows below can show which function also references each value verbatim.")
                            }.listRowBackground(Color(white: 0.08))
                        }

                        if entitlements.isEmpty {
                            Section {
                                Text("No entitlements blob in this binary's code signature.").font(.caption).foregroundStyle(Theme.subtle)
                            }.listRowBackground(Color(white: 0.08))
                        } else {
                            Section {
                                ForEach(flattenedManifestPairs(entitlements), id: \.key) { pair in manifestRow(pair) }
                            } header: {
                                Text("Entitlements (\(entitlements.count))")
                            } footer: {
                                Text("Parsed from this binary's own LC_CODE_SIGNATURE entitlements blob — present on any signed IPA, ad-hoc or App Store, unlike embedded.mobileprovision, which Apple strips from Store downloads.")
                            }.listRowBackground(Color(white: 0.08))
                        }

                        if !infoPlist.isEmpty {
                            Section {
                                ForEach(flattenedManifestPairs(infoPlist), id: \.key) { pair in manifestRow(pair) }
                            } header: {
                                Text("Info.plist (\(infoPlist.count) top-level keys)")
                            } footer: {
                                Text("Orange rows show a real, literal match — the exact plist/entitlement value also appears as a string a function in this binary references. This is not a claim about what that entitlement unlocks, only that the same bytes appear in both places.")
                            }.listRowBackground(Color(white: 0.08))
                        }
                    }
                    .scrollContentBackground(.hidden).background(Color.black)
                }
            }
            .background(Color.black)
            .navigationTitle("Info.plist & Entitlements").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { showManifest = false } } }
        }
        .preferredColorScheme(.dark)
    }

    private var functionListResults: [(address: UInt64, name: String)] {
        let q = functionListQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return functionIndex }
        return functionIndex.filter {
            $0.name.lowercased().contains(q) || String(format: "%llx", $0.address).contains(q)
        }
    }

    private var functionListSheet: some View {
        NavigationStack {
            Group {
                switch functionIndexState {
                case .idle, .loading:
                    VStack(spacing: 18) {
                        AirShareWatermark(size: 96)
                        VStack(spacing: 10) {
                            ProgressView(value: functionListLoadProgress).tint(blue).frame(width: 180)
                            Text("Reading LC_FUNCTION_STARTS + LC_SYMTAB…").font(.caption).foregroundStyle(Theme.subtle)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .empty:
                    VStack(spacing: 10) {
                        Image(systemName: "function").font(.largeTitle).foregroundStyle(Theme.subtle)
                        Text("No LC_FUNCTION_STARTS in this binary.").font(.subheadline).foregroundStyle(Theme.text)
                        Text("Some strip passes remove it along with the symbol table. Enter a VA to decode a window starting there instead.")
                            .font(.caption).foregroundStyle(Theme.subtle).multilineTextAlignment(.center).padding(.horizontal, 30)
                        HStack {
                            TextField("0x100004000", text: $cfgFindQuery)
                                .font(.system(size: 13, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .padding(8).background(Color(white: 0.12)).clipShape(RoundedRectangle(cornerRadius: 8))
                            Button("Jump") { jumpToCFGFindEntry() }.foregroundStyle(blue)
                        }
                        .padding(.horizontal, 30).padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready:
                    List {
                        Section {
                            ForEach(functionListResults, id: \.address) { fn in
                                Button {
                                    disasmVA = String(format: "0x%llx", fn.address)
                                    cfgPicked = true
                                    autoShowInfoOnLoad = true
                                    cfgCallers = []; cfgCallersState = .idle; cfgRefStrings = []; cfgRefSelectors = []; cfgRefClasses = []
                                    showFunctionList = false
                                    Task { await openLocalCFG() }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(fn.name).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1)
                                            Text(String(format: "0x%llx", fn.address)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.subtle)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.forward.circle").foregroundStyle(blue)
                                    }
                                }
                            }
                        } header: {
                            Text("\(functionListResults.count) of \(functionIndex.count) functions — real LC_FUNCTION_STARTS entries")
                        }.listRowBackground(Color(white: 0.08))
                    }
                    .scrollContentBackground(.hidden).background(Color.black)
                    .searchable(text: $functionListQuery, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search name or address")
                }
            }
            .background(Color.black)
            .navigationTitle("Functions").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { showFunctionList = false } } }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Objective-C class & method browser
    //
    // Every entry here is a real -[Class selector:] / +[Class selector:]
    // symbol straight from LC_SYMTAB — the standard mangling clang emits for
    // every compiled method — cross-checked against LC_FUNCTION_STARTS so
    // only a symbol that's ALSO confirmed as a real function entry point
    // counts as "verified". No __objc_classlist / class_ro_t struct layout
    // is parsed or guessed at. Picking a method here feeds the exact same
    // pipeline as the Functions list or String Search: CFG, references,
    // and the Call Graph all key off the same real address.

    /// Primary source: real __objc_classlist → class_t → class_ro_t →
    /// method_list_t metadata (see `MachOTools.objcClasses`). This is what
    /// actually has data on a typical stripped release binary — the
    /// Objective-C runtime needs this metadata at launch regardless of
    /// LC_SYMTAB stripping. Supplemented (never overridden) by any
    /// "-[Class sel]"/"+[Class sel]" LC_SYMTAB strings the metadata pass
    /// didn't already cover, for the rarer binary that still has those.
    private var objcMethods: [(address: UInt64, cls: String, category: String?, isClassMethod: Bool, selector: String, typeEncoding: String?)] {
        var seen = Set<String>()
        var out: [(UInt64, String, String?, Bool, String, String?)] = []

        for cls in objcClassList {
            for m in cls.methods {
                let key = "\(m.isClassMethod)|\(cls.name)|\(m.selector)"
                guard seen.insert(key).inserted else { continue }
                out.append((m.impAddress, cls.name, nil, m.isClassMethod, m.selector, m.typeEncoding))
            }
        }

        guard !symbolTable.isEmpty else { return out }
        for (addr, name) in symbolTable {
            guard name.hasPrefix("-[") || name.hasPrefix("+[") , name.hasSuffix("]") else { continue }
            let isClassMethod = name.hasPrefix("+")
            let inner = name.dropFirst(2).dropLast()
            guard let spaceIdx = inner.firstIndex(of: " ") else { continue }
            let clsPart = String(inner[inner.startIndex..<spaceIdx])
            let selector = String(inner[inner.index(after: spaceIdx)...])
            guard !clsPart.isEmpty, !selector.isEmpty else { continue }
            var cls = clsPart
            var category: String? = nil
            if let parenOpen = clsPart.firstIndex(of: "("), clsPart.hasSuffix(")") {
                cls = String(clsPart[clsPart.startIndex..<parenOpen])
                category = String(clsPart[clsPart.index(after: parenOpen)..<clsPart.index(before: clsPart.endIndex)])
            }
            // "Verified" = LC_FUNCTION_STARTS independently confirms a real
            // function begins at this exact address, not just metadata.
            guard let b = functionBounds(containing: addr), b.start == addr else { continue }
            let key = "\(isClassMethod)|\(cls)|\(selector)"
            guard seen.insert(key).inserted else { continue }
            out.append((addr, cls, category, isClassMethod, selector, nil))
        }
        return out
    }

    private var objcClassGroups: [(cls: String, methods: [(address: UInt64, category: String?, isClassMethod: Bool, selector: String, typeEncoding: String?)])] {
        let q = objcBrowserQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var grouped: [String: [(address: UInt64, category: String?, isClassMethod: Bool, selector: String, typeEncoding: String?)]] = [:]
        for m in objcMethods {
            if !q.isEmpty {
                let display = "\(m.isClassMethod ? "+" : "-")[\(m.cls) \(m.selector)]".lowercased()
                guard m.cls.lowercased().contains(q) || m.selector.lowercased().contains(q) || display.contains(q) else { continue }
            }
            grouped[m.cls, default: []].append((m.address, m.category, m.isClassMethod, m.selector, m.typeEncoding))
        }
        return grouped.map { (cls: $0.key, methods: $0.value.sorted { $0.selector < $1.selector }) }.sorted { $0.cls < $1.cls }
    }

    private func pickObjCMethod(address: UInt64) {
        disasmVA = String(format: "0x%llx", address)
        cfgPicked = true
        autoShowInfoOnLoad = true
        cfgCallers = []; cfgCallersState = .idle; cfgRefStrings = []; cfgRefSelectors = []; cfgRefClasses = []
        showObjCBrowser = false
        Task { await openLocalCFG() }
    }

    private var objcBrowserSheet: some View {
        NavigationStack {
            Group {
                if functionIndexState == .idle || functionIndexState == .loading {
                    VStack(spacing: 18) {
                        AirShareWatermark(size: 96)
                        VStack(spacing: 10) {
                            ProgressView(value: functionListLoadProgress).tint(blue).frame(width: 180)
                            Text("Reading __objc_classlist + LC_FUNCTION_STARTS + LC_SYMTAB…").font(.caption).foregroundStyle(Theme.subtle)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if objcMethods.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "curlybraces").font(.largeTitle).foregroundStyle(Theme.subtle)
                        Text("No Objective-C methods found.").font(.subheadline).foregroundStyle(Theme.text)
                        Text("Checked both this binary's __objc_classlist runtime metadata and its LC_SYMTAB -[Class selector:] entries — neither turned up anything, so this is most likely pure Swift/C with no Objective-C classes at all.")
                            .font(.caption).foregroundStyle(Theme.subtle).multilineTextAlignment(.center).padding(.horizontal, 30)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        Section {
                            Button { showAIHookCatalog = true } label: {
                                Label("AI Hook Catalog · Scan TXT / Markdown", systemImage: "brain.head.profile")
                            }
                            .font(.caption.weight(.semibold)).buttonStyle(.borderedProminent).tint(blue)
                            Button { exportClassHeaders() } label: {
                                Label("Export all class headers (.h)", systemImage: "doc.text")
                            }
                            .font(.caption.weight(.semibold)).buttonStyle(.bordered).tint(blue)
                        } footer: {
                            Text("One .h per class listing its real, verified methods (class names and method existence are real; argument/return types are flagged `id` placeholders — selectors carry no type info, so fill in real types from a class-dump before using as a compile-ready header).")
                        }.listRowBackground(Color(white: 0.08))

                        if !selectedTweakMethods.isEmpty {
                            Section {
                                Button { exportSwizzleDylib() } label: {
                                    Label("Generate swizzle dylib (\(selectedTweakMethods.count) selected)", systemImage: "hammer")
                                }
                                .font(.caption.weight(.semibold)).buttonStyle(.bordered).tint(blue)
                                Button(role: .destructive) { selectedTweakMethods.removeAll() } label: {
                                    Label("Clear selection", systemImage: "xmark.circle")
                                }.font(.caption)
                            } footer: {
                                Text("Builds a clang-buildable .m/.dylib skeleton that swizzles each selected method via the Objective-C runtime (method_setImplementation) — the same pattern your other injected-dylib rebrand projects use, not a jailbreak/Theos tweak.")
                            }.listRowBackground(Color(white: 0.08))
                        }

                        Section {
                            ForEach(objcClassGroups, id: \.cls) { group in
                                DisclosureGroup {
                                    ForEach(group.methods, id: \.address) { m in
                                        HStack {
                                            Button {
                                                if selectedTweakMethods.contains(m.address) {
                                                    selectedTweakMethods.remove(m.address)
                                                } else {
                                                    selectedTweakMethods.insert(m.address)
                                                }
                                            } label: {
                                                Image(systemName: selectedTweakMethods.contains(m.address) ? "checkmark.circle.fill" : "circle")
                                                    .foregroundStyle(selectedTweakMethods.contains(m.address) ? blue : Theme.subtle)
                                            }
                                            .buttonStyle(.plain)

                                            Button { pickObjCMethod(address: m.address) } label: {
                                                HStack {
                                                    VStack(alignment: .leading, spacing: 2) {
                                                        Text("\(m.isClassMethod ? "+" : "-")\(m.category.map { "(\($0)) " } ?? "")\(m.selector)")
                                                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1)
                                                        Text(String(format: "0x%llx", m.address)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.subtle)
                                                    }
                                                    Spacer()
                                                    Image(systemName: "arrow.forward.circle").foregroundStyle(blue).font(.caption)
                                                }
                                            }
                                        }
                                    }
                                } label: {
                                    Text(group.cls).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text)
                                }
                            }
                        } header: {
                            Text("\(objcMethods.count) methods across \(objcClassGroups.count) classes")
                        } footer: {
                            Text("Each method comes from this binary's real __objc_classlist/class_ro_t/method_list_t runtime metadata — the same data the Objective-C runtime itself reads at launch, so this works even when LC_SYMTAB is stripped — supplemented by any -[Class selector:]/+[Class selector:] LC_SYMTAB symbols the metadata pass didn't already cover. Tap the circle to select for the swizzle dylib generator; tap the row itself to open its CFG.")
                        }.listRowBackground(Color(white: 0.08))
                    }
                    .scrollContentBackground(.hidden).background(Color.black)
                    .searchable(text: $objcBrowserQuery, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search class or selector")
                }
            }
            .background(Color.black)
            .navigationTitle("Classes & Methods").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { showObjCBrowser = false } } }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Class header export
    //
    // One .h per class, listing its real, verified methods — reusing the
    // exact same `objcClassGroups` the browser above already built from
    // __objc_classlist runtime metadata (supplemented by LC_SYMTAB where
    // present). Class names, method existence, and instance-vs-class kind
    // are all real. Declared argument/return types in the signature itself
    // are still `id` placeholders — decoding a full Objective-C type-encoding
    // string into real C types isn't done here — but when the binary's
    // method_list_t carried a real type-encoding string (common even on
    // stripped release builds, since the runtime needs it for message
    // dispatch), the raw encoding is included verbatim as a trailing
    // comment, so you can read the real argument/return shape by eye
    // without this generator having to guess at it.

    private func classHeaderSource(for cls: String, methods: [(address: UInt64, category: String?, isClassMethod: Bool, selector: String, typeEncoding: String?)]) -> String {
        var decl = "@interface \(cls) : NSObject\n\n"
        for m in methods.sorted(by: { $0.selector < $1.selector }) {
            let argCount = m.selector.filter { $0 == ":" }.count
            let sig: String
            if argCount == 0 {
                sig = m.selector
            } else {
                let parts = m.selector.split(separator: ":").map(String.init)
                sig = parts.enumerated().map { i, part in "\(part):(id)arg\(i)" }.joined(separator: " ")
            }
            decl += "\(m.isClassMethod ? "+" : "-") (id)\(sig);"
            var comments: [String] = []
            if let cat = m.category { comments.append("category: \(cat)") }
            if let enc = m.typeEncoding, !enc.isEmpty { comments.append("encoding: \(enc)") }
            if !comments.isEmpty { decl += "  // \(comments.joined(separator: "  "))" }
            decl += "\n"
        }
        decl += "\n@end\n"
        return decl
    }

    private func exportClassHeaders() {
        guard !objcClassGroups.isEmpty else { return }
        var files: [(String, Data)] = []
        var combined = """
        // Auto-generated interface stubs — \(objcMethods.count) real
        // Objective-C methods across \(objcClassGroups.count) classes, from
        // the CFG Viewer's Classes & Methods browser.
        //
        // REAL: class names, which methods exist on each class, and
        // instance-vs-class kind — read directly from this binary's own
        // __objc_classlist/class_ro_t/method_list_t runtime metadata (the
        // same mechanism class-dump uses), which is why this still works on
        // a release build with LC_SYMTAB symbols stripped. Supplemented,
        // never overridden, by any "-[Class sel]"-style LC_SYMTAB entries
        // the metadata pass didn't already cover.
        // Where the binary's method_list_t carried a real type-encoding
        // string, it's included as a trailing `// encoding: ...` comment —
        // real, not guessed. The DECLARED signature below still uses `id`
        // for every argument/return type: decoding a type-encoding string
        // into real C types isn't done here, so treat this as a
        // method-existence stub, not a compile-ready header, until you
        // translate the encoding comments (or a class-dump) into real types.
        // Ivars are not included either — they weren't parsed in this pass.

        #import <Foundation/Foundation.h>


        """
        for group in objcClassGroups {
            let header = classHeaderSource(for: group.cls, methods: group.methods)
            combined += header + "\n"
            files.append(("\(group.cls).h", Data(header.utf8)))
        }
        files.append(("AllClasses.h", Data(combined.utf8)))
        do {
            let tmpDir = FileManager.default.temporaryDirectory
            let zipURL = tmpDir.appendingPathComponent("ClassHeaders.zip")
            try? FileManager.default.removeItem(at: zipURL)
            let archive = try Archive(url: zipURL, accessMode: .create)
            for (path, data) in files {
                try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                    data.subdata(in: Int(position) ..< Int(position) + size)
                }
            }
            UIActivityViewController.share(zipURL)
        } catch {
            cfgStatus = "Could not build the headers zip: \(error.localizedDescription)"
        }
    }

    // MARK: Swizzle dylib generator
    //
    // Builds a clang-buildable Objective-C runtime swizzle skeleton — a
    // constructor that overrides each selected method via the safe
    // class_addMethod/class_replaceMethod pattern (NSHipster/Mike Ash's
    // documented safe-swizzle shape), matching the same injected-rebrand-
    // dylib pattern already used elsewhere in this ecosystem, not a
    // jailbreak/Theos %hook tweak. Every real method picked here came from
    // the verified -[Class selector:] LC_SYMTAB browser above, so the
    // class/selector names are real. What's NOT real or knowable from a
    // selector alone is argument/return TYPES — every placeholder below is
    // `id`, loudly flagged, rather than guessed at. Everything else below
    // — correct class-vs-metaclass lookup, not stomping an inherited
    // superclass implementation, a no-op on re-entry, and a null-check for
    // a selector that doesn't resolve at all — is handled for real, not
    // just the method-body signatures.

    /// A valid, unique C identifier for one method's static storage.
    private func swizzleIdentifier(cls: String, selector: String, isClassMethod: Bool) -> String {
        let cleaned = (cls + "_" + selector).map { c -> Character in
            (c.isLetter || c.isNumber) ? c : "_"
        }
        return "\(isClassMethod ? "class" : "inst")_\(String(cleaned))"
    }

    private func swizzleSourceAndSelections() -> (source: String, count: Int)? {
        // Dedupe by (class, selector, isClassMethod): generating two swizzle
        // blocks for the exact same method in one constructor would make the
        // second block's class_addMethod fail against the first block's
        // just-added override, double-wrapping instead of cleanly failing —
        // so only the first selection of any given method is kept.
        var seenKeys = Set<String>()
        let selected = objcMethods
            .filter { selectedTweakMethods.contains($0.address) }
            .filter { seenKeys.insert("\($0.isClassMethod)|\($0.cls)|\($0.selector)").inserted }
        guard !selected.isEmpty else { return nil }
        let byClass = Dictionary(grouping: selected, by: { $0.cls })

        var body = ""
        for (cls, methods) in byClass.sorted(by: { $0.key < $1.key }) {
            body += "    // --- \(cls) ---\n"
            for m in methods.sorted(by: { $0.selector < $1.selector }) {
                let argCount = m.selector.filter { $0 == ":" }.count
                let ident = swizzleIdentifier(cls: cls, selector: m.selector, isClassMethod: m.isClassMethod)
                let blockArgs = (0..<argCount).map { "id arg\($0)" }.joined(separator: ", ")
                let blockSig = argCount == 0 ? "id self" : "id self, \(blockArgs)"
                let callArgs = (0..<argCount).map { ", arg\($0)" }.joined()
                let castArgTypes = (0..<argCount).map { _ in ", id" }.joined()
                // +methods live on the METACLASS, not the class — looking
                // them up and class_addMethod/class_replaceMethod'ing them
                // on `cls` itself (instead of object_getClass(cls)) would
                // silently do nothing. targetCls below is the class the
                // method actually needs to be added/replaced on.
                let lookupLine = m.isClassMethod
                    ? "Class targetCls = object_getClass(baseCls); // +methods live on the metaclass"
                    : "Class targetCls = baseCls;"
                body += """
                    {
                        Class baseCls = objc_getClass("\(cls)");
                        if (baseCls) {
                            \(lookupLine)
                            SEL sel_\(ident) = @selector(\(m.selector));
                            // class_getInstanceMethod walks the hierarchy, so this can
                            // return an INHERITED Method — that's fine, it's only read
                            // from here, never mutated directly.
                            Method originalMethod_\(ident) = class_getInstanceMethod(targetCls, sel_\(ident));
                            if (originalMethod_\(ident)) {
                                IMP originalImp_\(ident) = method_getImplementation(originalMethod_\(ident));
                                const char *typeEncoding_\(ident) = method_getTypeEncoding(originalMethod_\(ident));
                                IMP newImp_\(ident) = imp_implementationWithBlock(^id(\(blockSig)) {
                                    NSLog(@"[Swizzle] \(m.isClassMethod ? "+" : "-")[\(cls) \(m.selector)] called");
                                    return ((id (*)(id, SEL\(castArgTypes)))originalImp_\(ident))(self, sel_\(ident)\(callArgs));
                                });
                                // class_addMethod only succeeds if `targetCls` does NOT
                                // already implement this selector directly (an inherited
                                // method doesn't count as "already implements"). If it
                                // succeeds, the override now lives only on targetCls — the
                                // superclass's own implementation, and every OTHER
                                // subclass that inherits it, are untouched.
                                // originalImp_\(ident) above was captured before this call,
                                // so it's still the correct thing to chain to either way.
                                BOOL addedDirectly_\(ident) = class_addMethod(targetCls, sel_\(ident), newImp_\(ident), typeEncoding_\(ident));
                                if (!addedDirectly_\(ident)) {
                                    // targetCls already had its OWN implementation (not
                                    // inherited) — safe to replace it directly, since the
                                    // Method we read from is confirmed to belong to
                                    // targetCls itself, not a shared superclass.
                                    class_replaceMethod(targetCls, sel_\(ident), newImp_\(ident), typeEncoding_\(ident));
                                }
                            } else {
                                NSLog(@"[Swizzle] \(m.isClassMethod ? "+" : "-")[\(cls) \(m.selector)] not found at runtime — skipped (nothing was modified).");
                            }
                        }
                    }

                """
            }
        }

        let source = """
        #import <Foundation/Foundation.h>
        #import <objc/runtime.h>
        #import <objc/message.h>

        // Auto-generated Objective-C runtime swizzle skeleton — built from
        // \(selected.count) real, verified method symbols (each confirmed against
        // LC_FUNCTION_STARTS, picked from the CFG Viewer's Classes & Methods
        // browser). This is a plain clang dylib, NOT a Theos/jailbreak %hook
        // tweak — but note what's still true of ANY dylib like this:
        //
        // 1) This is not self-loading. A dylib's __attribute__((constructor))
        //    only runs once the dylib is actually LOADED into a running
        //    process by dyld. Nothing in this zip injects it — that's this
        //    app's own dylib-injection step (@executable_path/@rpath +
        //    folder picker), which adds the real LC_LOAD_DYLIB entry and
        //    re-signs the target so dyld is permitted to load it. Building
        //    this .dylib is necessary but not sufficient.
        // 2) Architecture must match the target slice exactly. Many modern
        //    App Store binaries are arm64e (pointer authentication); a
        //    plain arm64 dylib will not load into one. Check the target
        //    with `otool -hv <binary>` and set ARCH in the Makefile to
        //    match before building.
        // 3) The deployment target (-miphoneos-version-min) must be <= the
        //    target app's own minimum iOS version, or dyld can refuse to
        //    load this dylib into it.
        // 4) Linking: only Foundation/UIKit are linked by default. If the
        //    REAL types you fill in below need another framework, add it
        //    to the Makefile's -framework list — a missing framework is a
        //    link error, not a runtime crash, so you'll see it immediately.
        //
        // ============================ READ THIS ============================
        // Objective-C selector names do NOT encode argument or return types —
        // that information lives in each method's type-encoding string, which
        // this generator does not parse (it only had the verified symbol name
        // to go on). EVERY argument and return value below is typed `id` as a
        // placeholder. If the real method takes/returns a C primitive
        // (BOOL, int, CGFloat, a struct, …), this placeholder is a silent
        // ABI/calling-convention mismatch, not a compile error — fix the
        // types below from a real class-dump/header before shipping this.
        //
        // What IS handled correctly below, independent of the type fix:
        //   - class methods are looked up/overridden on the METACLASS
        //     (object_getClass(cls)), not the class — a +method swizzled on
        //     the class object itself would silently do nothing.
        //   - an inherited method is never mutated in place: class_addMethod
        //     is tried first, so if `targetCls` doesn't define the selector
        //     itself, the override lands only on targetCls, leaving the
        //     superclass (and every other subclass of it) untouched.
        //   - the whole constructor is a no-op if it somehow runs twice in
        //     one process (see generated_swizzle_did_run below) — swizzling
        //     the same method pair twice would otherwise double-wrap it.
        //   - a selector that doesn't resolve at runtime at all is logged
        //     and skipped, never force-unwrapped into a crash.
        // =====================================================================

        static BOOL generated_swizzle_did_run = NO;

        __attribute__((constructor))
        static void generated_swizzle_init(void) {
            // Guards against this constructor running more than once in the
            // same process — re-swizzling the same selector pair a second
            // time would wrap the already-wrapped IMP instead of cleanly
            // no-op'ing, so this is a hard stop, not a courtesy check.
            if (generated_swizzle_did_run) { return; }
            generated_swizzle_did_run = YES;

        \(body)}

        """
        return (source, selected.count)
    }

    private func exportSwizzleDylib() {
        guard let (source, count) = swizzleSourceAndSelections() else { return }
        let makefile = """
        # Plain clang dylib build — not Theos. These are NOT safe defaults to
        # build-and-ship blind; each one below must be checked against the
        # actual target binary first:
        #
        #   ARCH     — must match the target executable's slice exactly.
        #              Run `otool -hv TargetBinary` and look at the CPU
        #              subtype: arm64e (pointer authentication) and plain
        #              arm64 are NOT interchangeable — a mismatch fails to
        #              load, it does not silently "mostly work".
        #   IOS_MIN  — must be <= the target app's own deployment target,
        #              check with `otool -l TargetBinary | grep -A3 MIN_VERSION`.
        #
        # Override either at build time, e.g.: make ARCH=arm64e IOS_MIN=16.0

        ARCH     ?= arm64
        IOS_MIN  ?= 14.0
        SDK       = $(shell xcrun --sdk iphoneos --show-sdk-path)
        TARGET    = GeneratedSwizzle.dylib

        all:
        \tclang -dynamiclib \\
        \t\t-arch $(ARCH) \\
        \t\t-isysroot $(SDK) \\
        \t\t-miphoneos-version-min=$(IOS_MIN) \\
        \t\t-framework Foundation -framework UIKit \\
        \t\t-install_name @rpath/$(TARGET) \\
        \t\t-o $(TARGET) GeneratedSwizzle.m

        clean:
        \trm -f $(TARGET)
        """
        let readme = """
        # Generated Swizzle Dylib

        Built from \(count) real, verified Objective-C method(s) picked in the
        CFG Viewer's Classes & Methods browser — each one's class/selector name
        came straight from a real `-[Class selector:]` / `+[Class selector:]`
        LC_SYMTAB symbol, confirmed as a real function entry by LC_FUNCTION_STARTS.

        ## What's handled correctly already

        - **Class vs. instance lookup**: `+` methods are looked up and overridden
          on the metaclass (`object_getClass(cls)`), `-` methods on the class
          itself — swizzling a `+` method on the class object directly would
          silently do nothing.
        - **Inheritance**: uses the standard safe-swizzle pattern
          (`class_addMethod` first, `class_replaceMethod` only if that fails).
          If a selected class inherits the method rather than overriding it,
          the new implementation is added directly on that class only — the
          superclass, and any other subclass that also inherits it, are left
          completely untouched.
        - **Repeated swizzling**: the whole constructor is guarded by a
          `generated_swizzle_did_run` flag, so if the dylib's constructor
          somehow runs twice in one process, the second run is a no-op
          instead of double-wrapping every hook.
        - **Methods that don't resolve**: if a selector doesn't exist on the
          class at runtime at all, it's logged and skipped — nothing is
          force-unwrapped into a crash.

        ## What you still have to fix before this builds or runs correctly

        - **Types**: every argument/return type in `GeneratedSwizzle.m` is a
          placeholder `id`. Selector names carry no type information — pull
          the real types from a class-dump or header. A wrong type here is a
          silent ABI/calling-convention mismatch, not a compile error.
        - **Architecture**: the Makefile's `ARCH` must match the target
          binary's real slice (arm64 vs. arm64e) — check with `otool -hv`.
          A mismatch means dyld refuses to load this dylib at all.
        - **Deployment target**: `IOS_MIN` must be <= the target app's own
          minimum iOS version, or dyld can refuse to load this into it.
        - **Linking**: only Foundation/UIKit are linked. Once you fill in
          real types, add whatever framework those types actually need.
        - **Loading is not automatic**: a `__attribute__((constructor))` only
          runs once the OS has actually loaded this dylib into the target
          process. This zip only produces the `.dylib` — getting it into the
          target is this app's own dylib-injection step
          (`@executable_path`/`@rpath` + the folder picker), which adds the
          real load-command entry and re-signs the app so the OS permits
          loading an extra, non-Apple dylib into it. Skipping that step means
          this constructor never runs, no matter how correct the code is.
        - **GitHub Actions build**: the included `.github/workflows/build-dylib.yml`
          builds an arm64 iOS dylib and uploads it as `GeneratedSwizzle-ios-arm64`.
          Put these files in a GitHub repository, push to `main`/`master`, or run
          the workflow manually. Download the artifact from Actions.
        - **AirCore signing sheet**: use `Signing Sheet → Dylib Injection → Add
          library (.dylib, .framework)` and select the downloaded artifact's
          `GeneratedSwizzle.dylib`. AirCore then stages it in the existing
          injection list for your own test app.
        """
        do {
            let tmpDir = FileManager.default.temporaryDirectory
            let zipURL = tmpDir.appendingPathComponent("GeneratedSwizzleDylib.zip")
            try? FileManager.default.removeItem(at: zipURL)
            let archive = try Archive(url: zipURL, accessMode: .create)
            let workflow = """
            name: Build Generated Diagnostic Dylib

            on:
              workflow_dispatch:
              push:
                branches: [ main, master ]

            permissions:
              contents: read

            jobs:
              build-dylib:
                runs-on: macos-15
                timeout-minutes: 15
                steps:
                  - uses: actions/checkout@v4
                  - name: Build iOS arm64 dylib
                    shell: bash
                    run: |
                      set -euo pipefail
                      SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
                      clang -dynamiclib -arch arm64 -isysroot "$SDK" \
                        -miphoneos-version-min=14.0 \
                        -framework Foundation -framework UIKit \
                        -install_name @rpath/GeneratedSwizzle.dylib \
                        -o GeneratedSwizzle.dylib GeneratedSwizzle.m
                      file GeneratedSwizzle.dylib
                      xcrun --sdk iphoneos --find clang >/dev/null
                  - name: Upload dylib artifact
                    uses: actions/upload-artifact@v4
                    with:
                      name: GeneratedSwizzle-ios-arm64
                      path: GeneratedSwizzle.dylib
                      if-no-files-found: error
            """
            let files: [(String, Data)] = [
                ("GeneratedSwizzle.m", Data(source.utf8)),
                ("Makefile", Data(makefile.utf8)),
                ("README.md", Data(readme.utf8)),
                (".github/workflows/build-dylib.yml", Data(workflow.utf8)),
            ]
            for (path, data) in files {
                try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                    data.subdata(in: Int(position) ..< Int(position) + size)
                }
            }
            UIActivityViewController.share(zipURL)
        } catch {
            cfgStatus = "Could not build the dylib project zip: \(error.localizedDescription)"
        }
    }

    // MARK: Function Info — a plain-English index of what this function connects to.
    // Every line here comes from real, already-decoded data: Capstone's instruction
    // counts, its own resolved string/class xrefs, the real callees it dials out to,
    // and a real cross-reference scan for who calls it. Nothing is a semantic guess
    // about what the function "does" — just its honest connections, laid out for
    // someone who can't read the raw ARM64 above.

    private var functionInfoSheet: some View {
        NavigationStack {
            List {
                if let fn = cfgFunction {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(fn.name).font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundStyle(Theme.text)
                            Text(String(format: "0x%llx – 0x%llx · %lu bytes", fn.startAddress, fn.endAddress, fn.size))
                                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.subtle)
                            Text("\(fn.instructions.count) instructions · \(fn.basicBlockCount) basic blocks\(fn.boundaryIsBounded ? " · bounded by the next function" : "")")
                                .font(.caption).foregroundStyle(Theme.subtle)
                        }
                        HStack(spacing: 10) {
                            Button { Task { await preparePatchPreview(va: fn.startAddress, ret: false) } } label: {
                                Label("NOP entry", systemImage: "scissors")
                            }
                            Button { Task { await preparePatchPreview(va: fn.startAddress, ret: true) } } label: {
                                Label("RET entry", systemImage: "arrow.uturn.backward")
                            }
                        }
                        .font(.caption.weight(.semibold)).buttonStyle(.bordered).tint(blue)
                        if patches.contains(where: { $0.label.hasSuffix(String(format: "0x%llx", fn.startAddress)) }) {
                            Label("Patch queued for this function — applies at sign time", systemImage: "checkmark.seal.fill")
                                .font(.caption2).foregroundStyle(.green)
                        }
                    }.listRowBackground(Color(white: 0.08))

                    Section {
                        let stats = functionComplexity(for: fn)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            complexityTile("Basic blocks", "\(stats.nodeCount)")
                            complexityTile("Edges", "\(stats.edgeCount)")
                            complexityTile("Complexity", "\(stats.cyclomaticComplexity)")
                            complexityTile("Loops", "\(stats.loopCount)")
                            complexityTile("Branch blocks", "\(stats.branchBlockCount)")
                            complexityTile("Max out-degree", "\(stats.maxOutDegree)")
                        }
                        .padding(.vertical, 4)
                        Label(
                            stats.hasRecoveredName ? "Named — real symbol or recovered selector" : "Synthesized — no symbol found, named from its address",
                            systemImage: stats.hasRecoveredName ? "checkmark.seal" : "questionmark.circle"
                        )
                        .font(.caption).foregroundStyle(stats.hasRecoveredName ? .green : Theme.subtle)
                    } header: {
                        Text("Complexity")
                    } footer: {
                        Text("Cyclomatic complexity (E − N + 2) estimates how many independent paths run through this function — higher usually means more branching logic worth a closer look. Loops counts real back edges found by walking the same block graph the CFG viewer renders.")
                    }.listRowBackground(Color(white: 0.08))

                    Section {
                        if cfgRefStrings.isEmpty {
                            Text("No real string references resolved in this function.").font(.caption).foregroundStyle(Theme.subtle)
                        } else {
                            ForEach(cfgRefStrings, id: \.self) { s in
                                xrefRow(text: "\"\(s)\"") {
                                    stringIndexQuery = s
                                    showFunctionInfo = false
                                    showStringIndex = true
                                }
                            }
                        }
                    } header: {
                        Text("References — strings it touches")
                    } footer: {
                        Text("Resolved statically from the file's adrp+ldr/add pairs — not a live-process read, so this works on any IPA, not just TetherLess's own code. Tap one to find every other function that references it.")
                    }.listRowBackground(Color(white: 0.08))

                    Section {
                        if cfgRefSelectors.isEmpty {
                            Text("No Objective-C selectors referenced in this function.").font(.caption).foregroundStyle(Theme.subtle)
                        } else {
                            ForEach(cfgRefSelectors, id: \.self) { s in
                                xrefRow(text: "@selector(\(s))") {
                                    stringIndexQuery = s
                                    showFunctionInfo = false
                                    showStringIndex = true
                                }
                            }
                        }
                    } header: {
                        Text("Objective-C messages sent")
                    } footer: {
                        Text("Every adrp+ldr pair whose slot lands in __objc_selrefs — the ABI guarantees that table only ever holds selector names, so this is real, not a guess at which bl is objc_msgSend. Tap one to find every other function sending it.")
                    }.listRowBackground(Color(white: 0.08))

                    Section {
                        if cfgRefClasses.isEmpty {
                            Text("No Objective-C classes resolved in this function.").font(.caption).foregroundStyle(Theme.subtle)
                        } else {
                            ForEach(cfgRefClasses, id: \.self) { c in
                                xrefRow(text: c, weight: .semibold) {
                                    objcBrowserQuery = c
                                    showFunctionInfo = false
                                    showObjCBrowser = true
                                }
                            }
                        }
                    } header: {
                        Text("Objective-C classes")
                    } footer: {
                        Text("From __objc_classrefs slots matched against this class's real _OBJC_CLASS_$_ symbol in LC_SYMTAB — only resolves classes actually defined in this binary, not ones it merely imports. Tap one to open it in the Classes & Methods browser.")
                    }.listRowBackground(Color(white: 0.08))

                    Section {
                        if cfgImportedCalls.isEmpty {
                            Text("No calls into an external/imported API resolved in this function.").font(.caption).foregroundStyle(Theme.subtle)
                        } else {
                            ForEach(cfgImportedCalls, id: \.address) { entry in
                                HStack {
                                    Circle().fill(.purple).frame(width: 7, height: 7)
                                    Text(entry.name).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1)
                                }
                            }
                        }
                    } header: {
                        Text("Imported APIs called (\(cfgImportedCalls.count))")
                    } footer: {
                        Text("Resolved from LC_DYSYMTAB's indirect symbol table against each call's real branch target — the same mechanism otool -I uses, not a guess at what a stub does.")
                    }.listRowBackground(Color(white: 0.08))

                    Section {
                        if cfgCallTargets.isEmpty {
                            Text("Calls nothing outside itself in this window.").font(.caption).foregroundStyle(Theme.subtle)
                        } else {
                            ForEach(cfgCallTargets, id: \.address) { entry in
                                connectionRow(address: entry.address, name: entry.label)
                            }
                        }
                    } header: {
                        Text("Calls out to (\(cfgCallTargets.count))")
                    }.listRowBackground(Color(white: 0.08))

                    Section {
                        switch cfgCallersState {
                        case .idle, .loading:
                            HStack { ProgressView().tint(blue); Text("Scanning __text for real callers…").font(.caption).foregroundStyle(Theme.subtle) }
                        case .empty:
                            Text("No `bl` anywhere in __text resolves to this address — nothing in-module calls it directly (it may be an export, a callback target, or dead code).")
                                .font(.caption).foregroundStyle(Theme.subtle)
                        case .ready:
                            ForEach(cfgCallers, id: \.address) { entry in
                                connectionRow(address: entry.address, name: entry.name)
                            }
                        }
                    } header: {
                        Text("Called from (\(cfgCallers.count))")
                    } footer: {
                        Text("Found by scanning every real `bl` instruction in __text — not just this function's own window.")
                    }.listRowBackground(Color(white: 0.08))
                } else {
                    Text("No function loaded.").font(.caption).foregroundStyle(Theme.subtle)
                }
            }
            .scrollContentBackground(.hidden).background(Color.black)
            .navigationTitle("Function Info").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { showFunctionInfo = false } } }
        }
        .preferredColorScheme(.dark)
    }

    /// A tappable row in Function Info that jumps the CFG viewer to that address —
    /// lets you actually walk the real call graph in either direction.
    private func connectionRow(address: UInt64, name: String) -> some View {
        Button {
            disasmVA = String(format: "0x%llx", address)
            cfgPicked = true
            autoShowInfoOnLoad = true
            cfgCallers = []; cfgCallersState = .idle; cfgRefStrings = []; cfgRefSelectors = []; cfgRefClasses = []
            showFunctionInfo = false
            cfgFunction = nil
            Task { await openLocalCFG() }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(String(format: "0x%llx", address)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.subtle)
                }
                Spacer()
                Image(systemName: "arrow.forward.circle").foregroundStyle(blue)
            }
        }
    }

    /// A tappable row for a string/selector/class reference in Function Info
    /// that jumps to the real reverse-lookup for it — every other function
    /// that touches the same string, sends the same selector, or references
    /// the same class — instead of just listing it as inert text.
    private func xrefRow(text: String, weight: Font.Weight = .regular, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(text).font(.system(size: 12, weight: weight, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                Image(systemName: "arrow.forward.circle").foregroundStyle(blue).font(.caption)
            }
        }
    }

    /// Real, computed-not-guessed stats about a function's control flow —
    /// backs the "Complexity" section of Function Info. Everything here
    /// comes straight off the already-built basic-block graph (the same
    /// predecessor/successor data the CFG viewer renders), not a heuristic
    /// about what the function "looks like it does".
    private struct FunctionComplexity {
        var nodeCount: Int
        var edgeCount: Int
        /// McCabe cyclomatic complexity for a single-entry CFG: E - N + 2.
        var cyclomaticComplexity: Int
        var loopCount: Int
        var branchBlockCount: Int
        var maxOutDegree: Int
        var hasRecoveredName: Bool
    }

    private func functionComplexity(for fn: UCFunction) -> FunctionComplexity {
        let blocks = fn.basicBlocks
        let nodeCount = blocks.count
        let edgeCount = blocks.reduce(0) { $0 + ($1.successors?.count ?? 0) }
        let branchBlockCount = blocks.filter { ($0.successors?.count ?? 0) > 1 }.count
        let maxOutDegree = blocks.map { $0.successors?.count ?? 0 }.max() ?? 0
        // E - N + 2P, with P = 1 (one connected component: this function).
        let cyclomatic = max(1, edgeCount - nodeCount + 2)

        // Same iterative-DFS back-edge detection the native CFG canvas uses
        // (UCCFGView.computeLoopBlockIds in UCDisasmViewController.m) — a
        // block reached again while still on the DFS stack means the edge
        // that reached it loops back, i.e. a real loop in this function.
        var loopEdgeCount = 0
        if let entry = blocks.first(where: { $0.type == .entry || ($0.predecessors?.count ?? 0) == 0 }) ?? blocks.first {
            var stack: [UCBasicBlock] = [entry]
            var visited = Set<Int>()
            var onStack = Set<Int>()
            onStack.insert(entry.blockId)
            while let current = stack.last {
                let curId = current.blockId
                if visited.contains(curId) {
                    stack.removeLast()
                    onStack.remove(curId)
                    continue
                }
                visited.insert(curId)
                // `successors` is an ObjC `NSArray<UCBasicBlock *> *` bridged into
                // Swift as `[Any]` here (not `[UCBasicBlock]`), so each element has
                // to be cast before `.blockId` is reachable on it. The `for case
                // let ... as` form skips anything that isn't a UCBasicBlock instead
                // of force-casting and crashing on a stray entry.
                for case let succ as UCBasicBlock in current.successors ?? [] {
                    let succId = succ.blockId
                    if visited.contains(succId) && onStack.contains(succId) {
                        loopEdgeCount += 1
                        continue
                    }
                    if !visited.contains(succId) {
                        stack.append(succ)
                        onStack.insert(succId)
                    }
                }
            }
        }

        // "sub_<hex>" is this codebase's synthesized fallback name for a
        // function nothing else could name — anything else means a real
        // symbol or recovered Objective-C selector was found for it.
        let hasRecoveredName = !fn.name.hasPrefix("sub_")

        return FunctionComplexity(
            nodeCount: nodeCount,
            edgeCount: edgeCount,
            cyclomaticComplexity: cyclomatic,
            loopCount: loopEdgeCount,
            branchBlockCount: branchBlockCount,
            maxOutDegree: maxOutDegree,
            hasRecoveredName: hasRecoveredName
        )
    }

    /// One stat tile in the Complexity section.
    private func complexityTile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundStyle(Theme.text)
            Text(label).font(.caption2).foregroundStyle(Theme.subtle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Interactive call graph — the view

    private var callGraphSheet: some View {
        NavigationStack {
            Group {
                if let root = callGraphRoot {
                    List {
                        Section {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(root.name).font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundStyle(Theme.text)
                                Text(String(format: "0x%llx", root.address)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.subtle)
                            }
                            Button {
                                Task {
                                    let sites = await scanCallerSites(of: root.address)
                                    await prepareBatchPatch(callSites: sites, title: "NOP \(sites.count) real caller\(sites.count == 1 ? "" : "s") of \(root.name)")
                                }
                            } label: {
                                Label("Preview: patch all real callers (NOP)", systemImage: "scissors.badge.ellipsis")
                            }.font(.caption.weight(.semibold)).buttonStyle(.bordered).tint(blue)
                        }.listRowBackground(Color(white: 0.08))

                        Section {
                            CallGraphTree(node: root, direction: .callees, blue: blue,
                                          onExpand: { n in Task { await loadCallees(for: n) } },
                                          onJump: { addr, kind in jumpCallGraph(to: addr, kind: kind) })
                        } header: {
                            Text("Calls out to")
                        } footer: {
                            Text("Green = resolves to another real function. Purple = a real imported API, resolved via LC_DYSYMTAB's indirect symbol table (otool -I's own mechanism). Orange = a branch target that's neither — not covered by LC_FUNCTION_STARTS nor a recognized stub. Red = an indirect call through a register (blr), with no static target at all. Expand up to 3 levels out; tap a row to open its CFG (imported/unresolved rows have nothing local to open).")
                        }.listRowBackground(Color(white: 0.08))

                        Section {
                            CallGraphTree(node: root, direction: .callers, blue: blue,
                                          onExpand: { n in Task { await loadCallers(for: n) } },
                                          onJump: { addr, kind in jumpCallGraph(to: addr, kind: kind) })
                        } header: {
                            Text("Called from")
                        } footer: {
                            Text("Every real `bl` in __text that resolves to each node's address — scanned fresh per node, not limited to one function's own window.")
                        }.listRowBackground(Color(white: 0.08))
                    }
                    .scrollContentBackground(.hidden).background(Color.black)
                } else {
                    VStack(spacing: 18) {
                        AirShareWatermark(size: 96)
                        VStack(spacing: 10) {
                            ProgressView(value: 0.5).tint(blue).frame(width: 180)
                            Text("Building call graph…").font(.caption).foregroundStyle(Theme.subtle)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                }
            }
            .background(Color.black)
            .navigationTitle("Call Graph").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { showCallGraph = false } } }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Strings

    private var stringsView: some View {
        VStack(spacing: 0) {
            // Category chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categories, id: \.0) { key, label in
                        Button { catFilter = key } label: {
                            Text(label).font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(catFilter == key ? Color(red: 0.2, green: 0.85, blue: 0.5) : Color(red: 0.2, green: 0.85, blue: 0.5).opacity(0.14))
                                .foregroundStyle(catFilter == key ? .black : Color(red: 0.2, green: 0.85, blue: 0.5))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            Divider().overlay(Color.white.opacity(0.08))

            List {
                if loading {
                    Section { HStack { Spacer(); ProgressView().tint(blue); Spacer() } }.listRowBackground(Color.clear)
                } else if filtered.isEmpty {
                    Section { Text(hits.isEmpty ? "No editable strings found." : "No matches.").foregroundStyle(Theme.subtle) }
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(filtered) { hit in
                        Button { if hit.editable == "yes" { editHit = hit } } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.string).font(.system(size: 15)).foregroundStyle(Theme.text).lineLimit(2)
                                HStack(spacing: 8) {
                                    Text(hit.module ?? "—").font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color(red: 0.2, green: 0.85, blue: 0.5))
                                    if let k = hit.kind, k.contains("string") || k == "cfstring" || k == "ustring" {
                                        Text("NSString").font(.system(size: 12, weight: .semibold)).foregroundStyle(blue)
                                    }
                                    Spacer()
                                    Text("\(hit.string.utf8.count)b").font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.subtle)
                                }
                                if patches.contains(where: { $0.fileOffset == hitOffset(hit) }) {
                                    Text("→ patched (applies at sign)").font(.system(size: 11)).foregroundStyle(.green)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.black)
                        .listRowSeparatorTint(Color.white.opacity(0.06))
                    }
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).background(Color.black)
        }
        .background(Color.black)
    }

    private var categories: [(String, String)] {
        [("all", "All"), ("paywall", "Paywall"), ("login", "Login"), ("url", "URL/API"), ("analytics", "Analytics"), ("settings", "Settings")]
    }

    private func editBadge(_ e: String?) -> some View {
        let (t, c): (String, Color) = e == "yes" ? ("EDITABLE", .green)
            : e == "limited" ? ("LIMITED", .orange)
            : e == "resource" ? ("RESOURCE", blue) : ("READ-ONLY", Theme.subtle)
        return Text(t).font(.system(size: 8.5, weight: .heavy, design: .monospaced)).kerning(0.5)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(c.opacity(0.18)).foregroundStyle(c).clipShape(Capsule())
    }

    private func hitOffset(_ h: AVXScanHit) -> Int { Int(h.address.replacingOccurrences(of: "0x", with: ""), radix: 16) ?? -1 }

    // MARK: Dependencies

    private var dependenciesView: some View {
        List {
            if let err = machoError { Section { Text(err).foregroundStyle(.orange) }.listRowBackground(Color(white: 0.08)) }
            if let slice = macho?.arm64 {
                Section("Linked (\(slice.dylibs.count))") {
                    ForEach(slice.dylibs, id: \.self) { Text($0).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text) }
                }.listRowBackground(Color(white: 0.08))
                if !slice.weakDylibs.isEmpty {
                    Section("Weak (\(slice.weakDylibs.count))") {
                        ForEach(slice.weakDylibs, id: \.self) { Text($0).font(.system(size: 12, design: .monospaced)).foregroundStyle(.orange) }
                    }.listRowBackground(Color(white: 0.08))
                }
                if !slice.rpaths.isEmpty {
                    Section("RPaths (\(slice.rpaths.count))") {
                        ForEach(slice.rpaths, id: \.self) { Text($0).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.subtle) }
                    }.listRowBackground(Color(white: 0.08))
                }
            } else {
                Section { Text("No arm64 slice found.").foregroundStyle(Theme.subtle) }.listRowBackground(Color(white: 0.08))
            }
        }
        .scrollContentBackground(.hidden).background(Color.black)
    }

    // MARK: Disassemble

    private var disassembleView: some View {
        List {
            Section {
                HStack {
                    TextField("VA e.g. 0x100004abc", text: $disasmVA)
                        .font(.system(size: 13, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Go") { Task { await disassembleAt() } }.foregroundStyle(blue)
                }
            }.listRowBackground(Color(white: 0.08))
            Section {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    Button { Task { await openLocalCFG() } } label: {
                        Label("CFG Viewer", systemImage: "point.3.connected.trianglepath.dotted")
                            .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                    }

                    Button {
                        Task { await openDisassemblerBrowser() }
                    } label: {
                        Label("Disassembler", systemImage: "list.bullet.rectangle")
                            .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                    }

                    Button {
                        guard cfgFunction != nil else { cfgStatus = "Open CFG Viewer once to build the annotated function."; return }
                        showAnalysisCenter = true
                    } label: {
                        Label("Analysis", systemImage: "square.grid.3x3")
                            .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                    }

                    Button {
                        openPseudocode()
                    } label: {
                        Label("Pseudocode", systemImage: "chevron.left.forwardslash.chevron.right")
                            .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                    }
                    .disabled(cfgFunction == nil)
                }
                .buttonStyle(.bordered)
                .tint(blue)
                .font(.footnote.weight(.semibold))
                if let cfgStatus {
                    Text(cfgStatus).font(.caption).foregroundStyle(Theme.subtle)
                }
            }.listRowBackground(Color(white: 0.08))
            if disasm.isEmpty {
                Section { Text("Enter a virtual address to disassemble 96 instructions.").font(.caption).foregroundStyle(Theme.subtle) }
                    .listRowBackground(Color(white: 0.08))
            } else {
                Section {
                    ForEach(Array(disasm.enumerated()), id: \.offset) { _, insn in
                        HStack(spacing: 10) {
                            Text(String(format: "0x%llx", insn.va)).font(.system(size: 11, design: .monospaced)).foregroundStyle(blue)
                            Text("\(insn.mnem) \(insn.ops)").font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text)
                            Spacer()
                        }
                    }
                }.listRowBackground(Color(white: 0.08))
            }
        }
        .scrollContentBackground(.hidden).background(Color.black)
    }

    // MARK: Patch Functions

    private var patchView: some View {
        List {
            Section {
                Text("Disassemble a function (Disassemble ARM64), then NOP or RET its entry to neutralize it. Patches apply to the binary at sign time.")
                    .font(.caption).foregroundStyle(Theme.subtle)
            }.listRowBackground(Color(white: 0.08))
            Section {
                HStack {
                    TextField("Entry VA e.g. 0x100004abc", text: $disasmVA)
                        .font(.system(size: 13, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Button { Task { await patchFunc(ret: false) } } label: { Label("NOP first instruction", systemImage: "scissors") }.foregroundStyle(blue)
                Button { Task { await patchFunc(ret: true) } } label: { Label("RET first instruction (return early)", systemImage: "arrow.uturn.backward") }.foregroundStyle(blue)
            }.listRowBackground(Color(white: 0.08))
            if !patches.isEmpty {
                Section("Pending patches (\(patches.count))") {
                    ForEach(patches) { p in
                        HStack {
                            Text(p.label).font(.system(size: 12)).foregroundStyle(Theme.text)
                            Spacer()
                            Button { patches.removeAll { $0.id == p.id } } label: { Image(systemName: "trash").foregroundStyle(.red) }
                        }
                    }
                }.listRowBackground(Color(white: 0.08))
            }
        }
        .scrollContentBackground(.hidden).background(Color.black)
    }

    // MARK: Inject Data (Mcrypted-512)

    @State private var showInjectPicker = false
    @State private var injectWords: [String] = []       // active recovery key (24 words, 256-bit)
    @State private var injectEntropy: Data? = nil
    @State private var showKeyScreen = false
    @State private var enterWords = ""                  // paste box for an existing key
    @State private var injectStatus: String?
    @State private var injectError: String?
    @State private var extracted: (name: String, data: Data)?
    @State private var showExtractShare = false

    private var injectDataView: some View {
        List {
            Section {
                Text("Hide a picture or document inside the app binary. It's encrypted with Mcrypted-512 (AES-256-GCM + HMAC-SHA-512) using a 24-word (256-bit) recovery key and appended to the main Mach-O before signing, so it rides inside the signed app.")
                    .font(.caption).foregroundStyle(Theme.subtle)
            }.listRowBackground(Color(white: 0.08))

            Section("Recovery key") {
                if injectWords.isEmpty {
                    Button { generateKey() } label: { Label("Generate new 12-word key", systemImage: "key.horizontal.fill") }
                    NavigationLink { enterKeyView } label: { Label("Enter an existing key", systemImage: "square.and.pencil") }
                } else {
                    Button { showKeyScreen = true } label: {
                        Label("View & verify key (\(injectWords.prefix(2).joined(separator: " "))…)", systemImage: "key.fill")
                    }
                    Button(role: .destructive) { injectWords = []; injectEntropy = nil; injectBlob = nil } label: {
                        Label("Clear key", systemImage: "trash")
                    }
                }
            }.listRowBackground(Color(white: 0.08))

            Section("Payload") {
                Button { injectError = nil; injectStatus = nil; showInjectPicker = true } label: {
                    Label(injectName.isEmpty ? "Choose file to hide" : injectName, systemImage: "doc.badge.plus")
                }
                Button { embedPayload() } label: {
                    Label(injectBlob == nil ? "Encrypt & stage for signing" : "Re-encrypt", systemImage: "lock.fill")
                }
                .disabled(injectName.isEmpty || injectEntropy == nil || pendingFile == nil)
                if injectBlob != nil {
                    HStack {
                        Label("Staged — embeds when you Sign IPA", systemImage: "checkmark.seal.fill").foregroundStyle(.green).font(.caption)
                        Spacer()
                        Button { injectBlob = nil; injectStatus = nil } label: { Image(systemName: "trash").foregroundStyle(.red) }
                    }
                }
                if let injectStatus { Text(injectStatus).font(.caption).foregroundStyle(.green) }
                if let injectError { Text(injectError).font(.caption).foregroundStyle(.orange) }
            }.listRowBackground(Color(white: 0.08))

            Section("Recover from this IPA") {
                Text(injectWords.isEmpty ? "Enter or generate a key above, then extract." : "Uses the key above.")
                    .font(.caption).foregroundStyle(Theme.subtle)
                Button { Task { await extractPayload() } } label: { Label("Extract hidden payload", systemImage: "lock.open.fill") }
                    .disabled(injectEntropy == nil)
                NavigationLink { McryptedRecoverView(embeddedInSheet: true) } label: {
                    Label("Recover from another IPA…", systemImage: "app.badge")
                }
                if let extracted {
                    HStack {
                        Label("\(extracted.name) · \(ByteCountFormatter.string(fromByteCount: Int64(extracted.data.count), countStyle: .file))", systemImage: "doc.fill")
                            .font(.caption).foregroundStyle(Theme.text)
                        Spacer()
                        Button { showExtractShare = true } label: { Image(systemName: "square.and.arrow.up").foregroundStyle(blue) }
                    }
                }
            }.listRowBackground(Color(white: 0.08))
        }
        .scrollContentBackground(.hidden).background(Color.black)
        .sheet(isPresented: $showInjectPicker) {
            DocPicker(types: [.item]) { urls in
                guard let u = urls.first else { return }
                let scoped = u.startAccessingSecurityScopedResource()
                defer { if scoped { u.stopAccessingSecurityScopedResource() } }
                if let d = try? Data(contentsOf: u) { pendingFile = d; injectName = u.lastPathComponent }
            }
        }
        .sheet(isPresented: $showKeyScreen) {
            McryptedKeyScreen(words: injectWords) { showKeyScreen = false }
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showExtractShare) {
            if let e = extracted {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(e.name)
                let _ = try? e.data.write(to: tmp)
                ShareSheet(items: [tmp])
            }
        }
    }

    private var enterKeyView: some View {
        List {
            Section("Enter your 24 words") {
                TextField("word1 word2 … word24", text: $enterWords, axis: .vertical)
                    .font(.system(size: 14, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Use this key") {
                    let ws = enterWords.lowercased().split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
                    if let e = Mcrypted512.entropy(fromWords: ws) {
                        injectWords = ws; injectEntropy = e; injectError = nil
                    } else { injectError = "Invalid key — need 24 valid words." }
                }
                .disabled(enterWords.split(separator: " ").count < 24)
                if let injectError { Text(injectError).font(.caption).foregroundStyle(.orange) }
            }.listRowBackground(Color(white: 0.08))
        }
        .scrollContentBackground(.hidden).background(Color.black)
        .navigationTitle("Enter Key").navigationBarTitleDisplayMode(.inline)
    }

    @State private var pendingFile: Data?

    private func generateKey() {
        let (w, e) = Mcrypted512.newRecoveryKey()
        injectWords = w; injectEntropy = e; injectBlob = nil
        showKeyScreen = true
    }

    private func embedPayload() {
        injectError = nil; injectStatus = nil
        guard let file = pendingFile else { injectError = "Pick a file first."; return }
        guard let e = injectEntropy else { injectError = "Generate or enter a key first."; return }
        do {
            let blob = try Mcrypted512.makeBlob(payload: file, filename: injectName, entropy: e)
            injectBlob = blob
            injectStatus = "Encrypted \(ByteCountFormatter.string(fromByteCount: Int64(file.count), countStyle: .file)) → \(ByteCountFormatter.string(fromByteCount: Int64(blob.count), countStyle: .file)) blob."
        } catch { injectError = error.localizedDescription }
    }

    private func extractPayload() async {
        injectError = nil; extracted = nil
        guard let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil) else {
            injectError = "Couldn't read the binary."; return
        }
        // Search the FULL (fat) binary bytes for the payload — it lives past the code.
        guard let full = await LocalBinaryScanner.mcryptedPayload(ipaURL: ipaURL) else {
            injectError = "Couldn't read the binary."; return
        }
        guard let e = injectEntropy else { injectError = "Enter or generate the key first."; return }
        do {
            let r = try Mcrypted512.extract(fromBinary: full, entropy: e)
            extracted = (name: r.filename, data: r.payload)
        } catch { injectError = error.localizedDescription }
        _ = ctx
    }


    // MARK: Engine calls

    private func runScan() async {
        loading = true
        if let r = await LocalBinaryScanner.scan(ipaURL: ipaURL, localPath: nil) { hits = r.hits }
        loading = false
    }

    private func disassembleAt() async {
        guard let va = UInt64(disasmVA.replacingOccurrences(of: "0x", with: ""), radix: 16),
              let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil) else { disasm = []; return }
        disasm = AVXDisassembler.disassemble(atVA: va, count: 96, thin: ctx.thin, segments: ctx.segments)
    }

    private func openPseudocode() {
        guard cfgFunction != nil else {
            cfgStatus = "Open CFG Viewer once to build the annotated function."
            return
        }
        showPseudocodeViewer = true
    }

    private func openDisassemblerBrowser() async {
        if cfgFunction != nil {
            showDisassemblerBrowser = true
            return
        }
        cfgStatus = "Loading annotated ARM64 disassembly…"
        guard let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil),
              let text = MachOTools.textSection(ctx.sections, in: ctx.thin) else {
            cfgStatus = "Unable to locate the __TEXT,__text section."
            return
        }
        let requestedVA = UInt64(disasmVA.replacingOccurrences(of: "0x", with: ""), radix: 16)
        let startVA = requestedVA.map { va in
            va >= text.vmaddr && va < text.vmaddr + UInt64(text.data.count) ? va : text.vmaddr
        } ?? text.vmaddr
        let delta = Int(startVA - text.vmaddr)
        let maxBytes = min(64 * 1024, max(0, text.data.count - delta))
        guard maxBytes >= 4 else {
            cfgStatus = "Not enough executable bytes for disassembly."
            return
        }
        let window = text.data.subdata(in: delta ..< delta + maxBytes)
        guard let result = UCDisassembler.sharedInstance().disassembleData(window, baseAddress: startVA),
              !result.instructions.isEmpty else {
            cfgStatus = "Capstone could not decode this ARM64 region."
            return
        }
        let blocks = UCDisassembler.sharedInstance().buildCFG(result.instructions) ?? []
        let function = UCFunction()
        function.startAddress = startVA
        function.endAddress = result.instructions.last.map { $0.address + UInt64($0.size) } ?? startVA
        function.size = UInt(function.endAddress - function.startAddress)
        function.boundaryIsBounded = true
        function.name = disasmVA.isEmpty ? "__text @ \(String(format: "0x%llx", startVA))" : "Disassembly @ \(disasmVA)"
        function.instructions = result.instructions
        function.basicBlocks = blocks
        function.basicBlockCount = UInt(blocks.count)
        cfgFunction = function
        cfgStatus = "Capstone · \(result.instructions.count) instructions · \(blocks.count) blocks · bounded analysis window · annotations enabled"
        showDisassemblerBrowser = true
    }

    private func openLocalCFG() async {
        cfgStatus = "Loading ARM64 text with Capstone…"
        guard let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil),
              let text = MachOTools.textSection(ctx.sections, in: ctx.thin) else {
            cfgStatus = "Unable to locate the __TEXT,__text section."
            return
        }
        let requestedVA = UInt64(disasmVA.replacingOccurrences(of: "0x", with: ""), radix: 16)
        let startVA = requestedVA.map { va in
            va >= text.vmaddr && va < text.vmaddr + UInt64(text.data.count) ? va : text.vmaddr
        } ?? text.vmaddr
        let delta = Int(startVA - text.vmaddr)

        // Bound the decode window to the real function this address belongs to — the
        // next real LC_FUNCTION_STARTS entry after it — so picking a function shows
        // exactly that function's own section of the graph, not a wall of whatever
        // unrelated code happens to sit after it in memory. Falls back to a flat 64KB
        // safety cap only when no function table is available (functionIndex empty).
        let bounds = functionBounds(containing: startVA)
        let cap = bounds.map { Int($0.end - startVA) } ?? (64 * 1024)
        let maxBytes = min(max(cap, 4), min(64 * 1024, max(0, text.data.count - delta)))
        guard maxBytes >= 4 else {
            cfgStatus = "Not enough executable bytes for CFG analysis."
            return
        }
        let window = text.data.subdata(in: delta ..< delta + maxBytes)
        guard let result = UCDisassembler.sharedInstance().disassembleData(window, baseAddress: startVA),
              !result.instructions.isEmpty else {
            cfgStatus = "Capstone could not decode this ARM64 region."
            return
        }
        // disassembleData: already runs the shared annotation pass, so the
        // function and its CFG blocks inherit those exact annotated objects.
        let blocks = UCDisassembler.sharedInstance().buildCFG(result.instructions) ?? []
        guard !blocks.isEmpty else {
            cfgStatus = "No control-flow blocks were produced."
            return
        }
        let function = UCFunction()
        function.startAddress = startVA
        function.endAddress = result.instructions.last.map { $0.address + UInt64($0.size) } ?? startVA
        function.size = UInt(function.endAddress - function.startAddress)
        function.boundaryIsBounded = true
        if let b = bounds, b.start == startVA {
            function.name = b.name
        } else if let b = bounds {
            function.name = String(format: "%@+0x%llx", b.name, startVA - b.start)
        } else {
            function.name = disasmVA.isEmpty ? "__text CFG" : "CFG @ \(disasmVA)"
        }
        function.instructions = result.instructions
        function.basicBlocks = blocks
        function.basicBlockCount = UInt(blocks.count)
        cfgFunction = function
        let refs = references(for: result.instructions, thin: ctx.thin, sections: ctx.sections, segments: ctx.segments)
        cfgRefStrings = refs.strings
        cfgRefSelectors = refs.selectors
        cfgRefClasses = refs.classes
        cfgStatus = "Capstone · \(blocks.count) blocks · \(result.instructions.count) instructions · bounded analysis window"
        showCFGViewer = true
        if autoShowInfoOnLoad {
            autoShowInfoOnLoad = false
            showFunctionInfo = true
            Task { await loadCallers(of: function.startAddress) }
        }
    }

    private func patchFunc(ret: Bool) async {
        guard let va = UInt64(disasmVA.replacingOccurrences(of: "0x", with: ""), radix: 16) else { return }
        await preparePatchPreview(va: va, ret: ret)
    }

    /// Builds a real preview of what a NOP/RET patch at `va` would do —
    /// decoding the actual current bytes at that exact file offset (fresh
    /// Capstone decode, not assumed) so the original instruction shown is
    /// the real one sitting there right now, not a label. Nothing is queued
    /// here; `commitPatch` does that only after the user confirms.
    private func preparePatchPreview(va: UInt64, ret: Bool) async {
        guard let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil),
              let off = MachOTools.fileOffset(forVA: va, segments: ctx.segments) else {
            cfgStatus = "Could not resolve a file offset for 0x\(String(va, radix: 16))."
            return
        }
        guard off + 4 <= ctx.thin.count else {
            cfgStatus = "That address falls outside the binary's mapped bytes."
            return
        }
        let origBytes = Array(ctx.thin[off ..< off + 4])
        // NOP = 0x1F2003D5 (little-endian D503201F), RET = 0xC0035FD6.
        let newBytes: [UInt8] = ret ? [0xC0, 0x03, 0x5F, 0xD6] : [0x1F, 0x20, 0x03, 0xD5]
        let origText = decodeInstructionText(origBytes, at: va) ?? "(could not decode — raw bytes shown below)"
        let newText = decodeInstructionText(newBytes, at: va) ?? (ret ? "ret" : "nop")
        patchPreview = PatchPreview(va: va, fileOffset: off, ret: ret, originalBytes: origBytes, originalText: origText, newBytes: newBytes, newText: newText)
    }

    /// Fresh single-instruction Capstone decode of a raw 4-byte buffer at a
    /// given VA — shared by the single and batch patch-preview builders so
    /// the "original"/"replacement" text shown is always a real decode, not
    /// a label, in both flows.
    private func decodeInstructionText(_ bytes: [UInt8], at va: UInt64) -> String? {
        guard let result = UCDisassembler.sharedInstance().disassembleData(Data(bytes), baseAddress: va),
              let first = result.instructions.first else { return nil }
        return first.fullText
    }

    /// Actually queues the patch the user just confirmed in the preview sheet
    /// — identical write `patchAt` used to do immediately, just moved behind
    /// the confirm step so nothing lands in `patches` unseen.
    private func commitPatch(_ p: PatchPreview) {
        let label = "\(p.ret ? "RET" : "NOP") @ \(String(format: "0x%llx", p.va))"
        let patch = BinaryPatch(label: label, fileOffset: p.fileOffset, bytes: p.newBytes, original: p.originalBytes)
        patches.removeAll { $0.fileOffset == p.fileOffset }
        patches.append(patch)
        patchPreview = nil
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    // MARK: Batch patch preview — e.g. every real caller of a function, reviewed together

    /// Builds one `PatchPreview` per real address in `callSites` — same real
    /// decode (original bytes + a fresh Capstone pass) as the single-patch
    /// flow, just gathered into one confirm screen. Only NOPs call sites
    /// (overwriting the `bl` itself, not the callee) — a real limitation
    /// worth stating plainly: if the call's result is used afterward (a
    /// non-void return consumed by later code), NOPing it leaves that
    /// register's old/garbage value in place, which can misbehave. This
    /// builds the preview only; nothing is queued until confirmed.
    private func prepareBatchPatch(callSites: [UInt64], title: String) async {
        guard let ctx = await LocalBinaryScanner.binaryContext(ipaURL: ipaURL, localPath: nil) else {
            cfgStatus = "Could not open the binary to build patch previews."
            return
        }
        var items: [PatchPreview] = []
        for va in callSites {
            guard let off = MachOTools.fileOffset(forVA: va, segments: ctx.segments), off + 4 <= ctx.thin.count else { continue }
            let origBytes = Array(ctx.thin[off ..< off + 4])
            let newBytes: [UInt8] = [0x1F, 0x20, 0x03, 0xD5]   // NOP
            let origText = decodeInstructionText(origBytes, at: va) ?? "(could not decode — raw bytes shown below)"
            let newText = decodeInstructionText(newBytes, at: va) ?? "nop"
            items.append(PatchPreview(va: va, fileOffset: off, ret: false, originalBytes: origBytes, originalText: origText, newBytes: newBytes, newText: newText))
        }
        guard !items.isEmpty else {
            cfgStatus = "None of those call sites resolved to a patchable file offset."
            return
        }
        batchPatchPreview = BatchPatchPreview(title: title, items: items)
    }

    /// Queues every item in a confirmed batch — same single write `commitPatch`
    /// does, just looped, so every site lands in `patches` individually and
    /// can still be removed one at a time from the Pending patches list.
    private func commitBatchPatch(_ b: BatchPatchPreview) {
        for p in b.items {
            let label = "\(p.ret ? "RET" : "NOP") @ \(String(format: "0x%llx", p.va))"
            let patch = BinaryPatch(label: label, fileOffset: p.fileOffset, bytes: p.newBytes, original: p.originalBytes)
            patches.removeAll { $0.fileOffset == p.fileOffset }
            patches.append(patch)
        }
        batchPatchPreview = nil
    }

    private func batchPatchPreviewSheet(_ b: BatchPatchPreview) -> some View {
        NavigationStack {
            List {
                Section {
                    ForEach(b.items) { (p: PatchPreview) in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(String(format: "0x%llx", p.va)).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text)
                            Text("was: \(p.originalText)  [\(hex(p.originalBytes))]").font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.subtle).lineLimit(1)
                            Text("new: \(p.newText)  [\(hex(p.newBytes))]").font(.system(size: 10, design: .monospaced)).foregroundStyle(.orange).lineLimit(1)
                        }
                    }
                } header: {
                    Text(b.title)
                } footer: {
                    Text("Each row is the exact real instruction currently at that file offset, and the exact 4 bytes that would overwrite it. NOPing a call site that feeds its return value into later code can misbehave — review before queuing.")
                }.listRowBackground(Color(white: 0.08))

                Section {
                    Button(role: .destructive) { batchPatchPreview = nil } label: {
                        Label("Cancel", systemImage: "xmark")
                    }
                    Button { commitBatchPatch(b) } label: {
                        Label("Queue All \(b.items.count) Patches", systemImage: "checkmark.seal")
                    }.foregroundStyle(blue)
                }.listRowBackground(Color(white: 0.08))
            }
            .scrollContentBackground(.hidden).background(Color.black)
            .navigationTitle("Verify Batch Patch").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { batchPatchPreview = nil } } }
        }
        .preferredColorScheme(.dark)
    }

    private var patchPreviewSheet: some View {
        Group {
            if let p = patchPreview {
                patchPreviewDetail(p)
            } else {
                EmptyView()
            }
        }
    }

    /// Split out of `patchPreviewSheet` so the view-builder expression stays
    /// small enough for the type checker — a single giant `NavigationStack`
    /// with four inline `Section`s here previously caused "unable to
    /// type-check this expression in reasonable time" in CI.
    private func patchPreviewDetail(_ p: PatchPreview) -> some View {
        NavigationStack {
            List {
                Section {
                    Text(String(format: "0x%llx", p.va)).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text)
                    Text("File offset \(p.fileOffset) (0x\(String(p.fileOffset, radix: 16)))").font(.caption).foregroundStyle(Theme.subtle)
                } header: {
                    Text("Address")
                }.listRowBackground(Color(white: 0.08))

                Section {
                    Text(p.originalText).font(.system(size: 13, design: .monospaced)).foregroundStyle(Theme.text)
                    Text(hex(p.originalBytes)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.subtle)
                } header: {
                    Text("Original instruction — real bytes currently on disk")
                }.listRowBackground(Color(white: 0.08))

                Section {
                    Text(p.newText).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(.orange)
                    Text(hex(p.newBytes)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.subtle)
                } header: {
                    Text("Proposed replacement")
                } footer: {
                    Text("Queuing writes these exact 4 bytes over the original at the file offset above. The patch doesn't touch the binary until you sign — you can still remove it from the Pending patches list before then.")
                }.listRowBackground(Color(white: 0.08))

                Section {
                    Button(role: .destructive) { patchPreview = nil } label: {
                        Label("Cancel", systemImage: "xmark")
                    }
                    Button { commitPatch(p) } label: {
                        Label("Queue Patch", systemImage: "checkmark.seal")
                    }.foregroundStyle(blue)
                }.listRowBackground(Color(white: 0.08))
            }
            .scrollContentBackground(.hidden).background(Color.black)
            .navigationTitle("Verify Patch").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { patchPreview = nil } } }
        }
        .preferredColorScheme(.dark)
    }
}

private struct CFGViewerController: UIViewControllerRepresentable {
    let function: UCFunction

    func makeUIViewController(context: Context) -> UINavigationController {
        let vc = UCDisasmViewController(function: function, title: function.name)
        return UINavigationController(rootViewController: vc)
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
}

/// One expandable row of the interactive call graph, recursing into its own
/// children (depth-capped at 3) for whichever direction — callees or callers
/// — it was placed in. The row's label is a plain `Button` (tap → jump to
/// that function's CFG); the disclosure chevron is a separate gesture target
/// that lazily triggers the real scan for this node's own children the first
/// time it's opened, so nothing past the root is computed until asked for.
private struct CallGraphTree: View {
    @ObservedObject private var liveTheme = ThemeManager.shared   // re-read the accent live (auto-cycle) without rebuilding
    @ObservedObject var node: DeveloperToolSheet.CallGraphNode
    let direction: DeveloperToolSheet.CallGraphDirection
    let blue: Color
    let onExpand: (DeveloperToolSheet.CallGraphNode) -> Void
    let onJump: (UInt64, DeveloperToolSheet.CallGraphEdgeKind) -> Void

    @State private var expanded = false

    private var children: [DeveloperToolSheet.CallGraphNode] { direction == .callees ? node.callees : node.callers }
    private var loaded: Bool { direction == .callees ? node.calleesLoaded : node.callersLoaded }
    private var loading: Bool { direction == .callees ? node.isLoadingCallees : node.isLoadingCallers }
    private var canExpand: Bool { node.depth < 3 && (node.kind == .direct || node.kind == .root) }

    var body: some View {
        if node.depth == 0 || canExpand {
            DisclosureGroup(isExpanded: Binding(
                get: { expanded || node.depth == 0 },
                set: { newValue in
                    expanded = newValue
                    if newValue, !loaded, !loading { onExpand(node) }
                }
            )) {
                if loading {
                    HStack { ProgressView().tint(blue); Text("Scanning real \(direction == .callees ? "callees" : "callers")…").font(.caption).foregroundStyle(Theme.subtle) }
                } else if loaded && children.isEmpty {
                    Text(direction == .callees ? "Calls nothing further in this window." : "Nothing in-module calls this directly.")
                        .font(.caption).foregroundStyle(Theme.subtle)
                } else {
                    ForEach(children) { child in
                        CallGraphTree(node: child, direction: direction, blue: blue, onExpand: onExpand, onJump: onJump)
                    }
                }
            } label: {
                row
            }
        } else {
            row
        }
    }

    private var row: some View {
        Button { onJump(node.address, node.kind) } label: {
            HStack(spacing: 8) {
                Circle().fill(color(for: node.kind)).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(node.name)
                        .font(.system(size: 12, weight: node.depth == 0 ? .bold : .regular, design: .monospaced))
                        .foregroundStyle(Theme.text).lineLimit(1)
                    Text(String(format: "0x%llx", node.address)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.subtle)
                }
                Spacer()
                if node.kind == .direct || node.kind == .root {
                    Image(systemName: "arrow.forward.circle").foregroundStyle(blue).font(.caption)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func color(for kind: DeveloperToolSheet.CallGraphEdgeKind) -> Color {
        switch kind {
        case .root: return .blue
        case .direct: return .green
        case .imported: return .purple
        case .external: return .orange
        case .indirect: return .red
        }
    }
}

private struct AnalysisCenterController: UIViewControllerRepresentable {
    let function: UCFunction
    func makeUIViewController(context: Context) -> UINavigationController {
        UINavigationController(rootViewController: UCAnalysisCenterViewController(function: function))
    }
    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
}

private struct PseudocodeViewerController: UIViewControllerRepresentable {
    let function: UCFunction

    func makeUIViewController(context: Context) -> UINavigationController {
        let text = UCPseudocodeViewController.pseudocode(for: function)
        let vc = UCPseudocodeViewController(pseudocode: text, title: "Pseudocode")
        return UINavigationController(rootViewController: vc)
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
}

private struct DisassemblerBrowserController: UIViewControllerRepresentable {
    let function: UCFunction

    func makeUIViewController(context: Context) -> UINavigationController {
        let vc = UCDisassemblerBrowserViewController(function: function, title: "Disassembler")
        return UINavigationController(rootViewController: vc)
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
}

/// Adds a search bar to the Strings tool only.
private struct StringSearchable: ViewModifier {
    let mode: DeveloperToolSheet.Mode
    @Binding var text: String
    func body(content: Content) -> some View {
        if mode == .strings { content.searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search strings") }
        else { content }
    }
}

// MARK: - Mcrypted recovery-key screen (12-word grid + verify challenge)


struct McryptedKeyScreen: View {
    let words: [String]
    let onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var verifying = false
    @State private var challenge: [Int] = []        // 1-based positions to confirm
    @State private var answers: [Int: String] = [:]
    @State private var verifyResult: Bool?

    private let navy = Color(red: 0.11, green: 0.16, blue: 0.29)
    private let cell = Color(red: 0.20, green: 0.26, blue: 0.42)

    var body: some View {
        NavigationStack {
            Group { if verifying { verifyView } else { showView } }
                .background(Color(red: 0.07, green: 0.11, blue: 0.22).ignoresSafeArea())
                .navigationTitle("Mcrypted Key").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Done") { onDone(); dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { UIPasteboard.general.string = words.joined(separator: " ") } label: { Image(systemName: "doc.on.doc") }
                    }
                }
        }
    }

    private var showView: some View {
        ScrollView {
            VStack(spacing: 20) {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 34)).foregroundStyle(.white)
                    Text("Save these words in a secure place! You need them to decrypt your files if you lose this device. Anyone with this key can decrypt your payloads.")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                }
                .padding(16)
                .background(Color(red: 0.62, green: 0.44, blue: 0.05))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.orange, lineWidth: 2))
                .clipShape(RoundedRectangle(cornerRadius: 14))

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                        HStack(spacing: 8) {
                            Text("\(i+1)").font(.system(size: 15, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                            Text(w).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 14)
                        .background(cell).clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }

                Button {
                    startChallenge()
                } label: {
                    Text("Verify Key").font(.system(size: 17, weight: .bold)).foregroundStyle(Color(red: 0.07, green: 0.11, blue: 0.22))
                        .frame(maxWidth: .infinity).padding(.vertical, 16)
                        .background(Color(red: 0.62, green: 0.71, blue: 0.98)).clipShape(RoundedRectangle(cornerRadius: 16))
                }
                .padding(.top, 8)
            }
            .padding(20)
        }
    }

    private var verifyView: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text("Enter words \(challenge.map { "#\($0)" }.joined(separator: ", "))")
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ForEach(challenge, id: \.self) { pos in
                    HStack(spacing: 12) {
                        Text("#\(pos)").font(.system(size: 16, weight: .bold)).foregroundStyle(.white.opacity(0.6)).frame(width: 44, alignment: .leading)
                        TextField("word", text: Binding(get: { answers[pos] ?? "" }, set: { answers[pos] = $0 }))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .font(.system(size: 16, design: .monospaced)).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 12)
                            .background(cell).clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }

                if let verifyResult {
                    Text(verifyResult ? "✓ Key verified — you've backed it up correctly." : "✗ Doesn't match. Check the words and try again.")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(verifyResult ? .green : .orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 12) {
                    Button { verifying = false; verifyResult = nil } label: {
                        Text("Back").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 14).background(cell).clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    Button { checkChallenge() } label: {
                        Text("Check").font(.system(size: 16, weight: .bold)).foregroundStyle(Color(red: 0.07, green: 0.11, blue: 0.22))
                            .frame(maxWidth: .infinity).padding(.vertical, 14).background(Color(red: 0.62, green: 0.71, blue: 0.98)).clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(.top, 6)
            }
            .padding(20)
        }
    }

    private func startChallenge() {
        // 3 random distinct positions, presented in random order.
        challenge = Array(1...words.count).shuffled().prefix(3).shuffled()
        answers = [:]; verifyResult = nil; verifying = true
    }

    private func checkChallenge() {
        let ok = challenge.allSatisfy { pos in
            (answers[pos] ?? "").lowercased().trimmingCharacters(in: .whitespaces) == words[pos - 1]
        }
        verifyResult = ok
        if ok { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }
}
