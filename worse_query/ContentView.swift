//
//  ContentView.swift
//  worse_query
//
//  Created by Taj C on 8/20/26.
//

import SwiftUI

struct ContentView: View {
    private let appGroupIdentifier = "group.cc.forcequit.worse-query"
    private let gameTargets = [
        (name: "Free Fire TH", bundleID: "com.dts.freefireth"),
        (name: "Free Fire MAX", bundleID: "com.dts.freefiremax"),
        (name: "Free Fire VN", bundleID: "com.garena.ffvn")
    ]
    @StateObject private var console = Console()
    @State private var sandboxHandle: Int64?
    @State private var selectedGame = "com.dts.freefireth"
    @State private var path = ""
    @State private var targetContainerPath = ""
    @State private var isFindingTarget = false
    @State private var targetStatus = "Choose a game to locate its Documents folder."
    @State private var showInjectConfirmation = false

    private var hasAppGroupAccess: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) != nil
    }
    
    var body: some View {
        TabView {
        NavigationStack {
            Form {
                Section("Target Game") {
                    Picker("Game", selection: $selectedGame) {
                        ForEach(gameTargets, id: \.bundleID) { game in
                            Text(game.name).tag(game.bundleID)
                        }
                    }
                    .disabled(isFindingTarget || (sandboxHandle ?? -255) > 0)

                    HStack {
                        Text("Documents")
                        Spacer()
                        if isFindingTarget {
                            ProgressView()
                        } else {
                            Button("Find") { findTargetPath() }
                                .disabled((sandboxHandle ?? -255) > 0)
                        }
                    }
                    Text(path.isEmpty ? targetStatus : path)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(path.isEmpty ? .secondary : .primary)
                        .textSelection(.enabled)
                    Label(
                        hasAppGroupAccess ? "App Group sẵn sàng" : "Thiếu quyền App Group trong chữ ký ứng dụng",
                        systemImage: hasAppGroupAccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .font(.footnote)
                    .foregroundStyle(hasAppGroupAccess ? .green : .orange)
                }
                
                Section("Escape") {
                    Button("Consume Sandbox Extension") {
                        sandboxHandle = consumeExtension(path)
                    }
                    .disabled(path.isEmpty || !hasAppGroupAccess || (sandboxHandle ?? -255) > 0)
                    
                    Button("Release Sandbox Extension") {
                        releaseExtension(sandboxHandle ?? -255)
                        sandboxHandle = -255
                    }
                    .disabled(sandboxHandle ?? -255 < 0)
                }
                
                Section("Utilities") {
                    ShareLink(item: URL(fileURLWithPath: path)) {
                        Text("Share Contents")
                    }
                }
                .disabled(path.isEmpty)

                Section("Inject") {
                    Button {
                        showInjectConfirmation = true
                    } label: {
                        Label("Inject Patch Files", systemImage: "bolt.fill")
                    }
                    .disabled(path.isEmpty || isFindingTarget || !hasAppGroupAccess)
                }
                
                Section("Enumeration") {
                    // Reliable, but insanely slow
                    Button("Get Paths (pathleak)") {
                        leakPaths(path)
                    }
                    // Only works on directories that can get a parent directory extension (AppGroup and System on 27.x)
                    Button("Get Paths (parentdir)") {
                        listPaths(path)
                    }
                 }
                .disabled(path.isEmpty)
                
                Section("Log") {
                    ScrollViewReader { proxy in
                        ScrollView {
                            Text(console.output)
                                .font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id("bottom")
                        }
                        .frame(height: 240)
                        .onChange(of: console.output) { _, _ in
                            withAnimation {
                                proxy.scrollTo("bottom", anchor: .bottom)
                            }
                        }
                    }
                    Button("Clear") {
                        console.output = ""
                        print("hello (again)")
                    }
                }
            }
            .navigationTitle("worse_query")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog(
                "Inject patch files into this folder?",
                isPresented: $showInjectConfirmation,
                titleVisibility: .visible
            ) {
                Button("Inject", role: .destructive) {
                    injectPatchFiles(path)
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Assembly-CSharp-patch.bytes and localConfig.json will be written to the selected folder. Close the target app before injecting.")
            }
            .onAppear() {
                console.start()
                if !hasAppGroupAccess {
                    print("App Group \(appGroupIdentifier) is unavailable. Sign the app with a provisioning profile that includes this App Group entitlement.")
                }
                findTargetPath()
            }
            .onChange(of: selectedGame) { _, _ in findTargetPath() }
        }
        .tabItem { Label("Inject", systemImage: "bolt.fill") }

        FilesTabView()
            .tabItem { Label("Tệp", systemImage: "folder.fill") }
        }
    }

    func findTargetPath() {
        guard !isFindingTarget else { return }
        isFindingTarget = true
        path = ""
        targetContainerPath = ""
        targetStatus = "Searching installed game containers…"
        let bundleID = selectedGame

        DispatchQueue.global(qos: .userInitiated).async {
            let files = FileManager.default
            let foundContainer = app_container_path_for_bundle_identifier(bundleID)

            DispatchQueue.main.async {
                targetContainerPath = foundContainer ?? ""
                path = foundContainer.map {
                    URL(fileURLWithPath: $0, isDirectory: true)
                        .appendingPathComponent("Documents", isDirectory: true).path
                } ?? ""
                targetStatus = foundContainer == nil
                    ? "Could not locate the game container. Confirm the game is installed, then tap Find."
                    : "Game container found."
                isFindingTarget = false
                if !path.isEmpty { print("Target Documents: \(path)") }
            }
        }
    }

    func injectPatchFiles(_ folderPath: String) {
        let accessPath = targetContainerPath.isEmpty
            ? URL(fileURLWithPath: folderPath, isDirectory: true).deletingLastPathComponent().path
            : targetContainerPath
        let handle = (sandboxHandle ?? -255) > 0 ? (sandboxHandle ?? -255) : consumeExtension(accessPath, createDirectory: true)
        guard handle > 0 else {
            print("Injection stopped: could not get access to the target folder.")
            return
        }

        defer {
            releaseExtension(handle)
            sandboxHandle = -255
        }

        guard let bundleURL = Bundle.main.url(forResource: "PatchData", withExtension: "bundle"),
              let patchURL = Bundle(url: bundleURL)?.url(forResource: "Assembly-CSharp-patch", withExtension: "bytes"),
              let configURL = Bundle(url: bundleURL)?.url(forResource: "localConfig", withExtension: "json") else {
            print("PatchData.bundle or one of its files is missing from the app.")
            return
        }

        let fileManager = FileManager.default
        let targetDirectory = URL(fileURLWithPath: folderPath, isDirectory: true)
        do {
            try fileManager.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: targetDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw CocoaError(.fileNoSuchFile)
            }

            let payloads: [(source: URL, name: String)] = [
                (patchURL, "Assembly-CSharp-patch.bytes"),
                (configURL, "localConfig.json")
            ]
            var originals: [(url: URL, data: Data?)] = []
            for payload in payloads {
                let destination = targetDirectory.appendingPathComponent(payload.name)
                let existing = fileManager.fileExists(atPath: destination.path) ? try Data(contentsOf: destination) : nil
                originals.append((destination, existing))
            }

            var attempted: Int = 0
            do {
                for (index, payload) in payloads.enumerated() {
                    let destination = originals[index].url
                    let sourceData = try Data(contentsOf: payload.source)
                    try sourceData.write(to: destination, options: .atomic)
                    attempted = index + 1
                    guard try Data(contentsOf: destination) == sourceData else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
            } catch {
                for index in (0..<attempted).reversed() {
                    let original = originals[index]
                    if let data = original.data {
                        try? data.write(to: original.url, options: .atomic)
                    } else {
                        try? fileManager.removeItem(at: original.url)
                    }
                }
                throw error
            }
            print("Injected \(payloads.count) patch files into \(targetDirectory.path)")
        } catch {
            print("Patch injection failed: \(error.localizedDescription)")
        }
    }
    
    func leakPaths(_ filter: String) {
        let files = FileManager.default
        let baselineURL = files.temporaryDirectory.appendingPathComponent(".baseline_\(UUID().uuidString)")
        var baselineInode: UInt64 = 0
        do {
            try "helloworld".write(to: baselineURL, atomically: true, encoding: .utf8)
            var baselineInfo = stat()
            let baselinePath = baselineURL.path
            
            if stat(baselinePath, &baselineInfo) == 0 {
                baselineInode = baselineInfo.st_ino
                print("baseline: \(baselineInode)")
            } else {
                print("Failed to get baseline inode!")
            }
            
            try files.removeItem(at: baselineURL)
        } catch {
            print("Failed to get baseline inode: \(error)")
            return
        }
        
        print("This is gonna take a while...")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            let paths = pathleak(filter, baselineInode) ?? []
            print(paths.count)
            for path in paths {
                let handle = consumeExtension(path)
                if handle > 0 {
                    var buf = [CChar](repeating: 0, count: 512)
                    let len = getxattr(path, "com.apple.containermanager.identifier", &buf, 511, 0, 0)
                    if len > 0 {
                        let bundleID = String(cString: buf)
                        print()
                        print(bundleID + ": " + path)
                        print()
                    }
                    releaseExtension(handle)
                }
            }
            print("Done!")
        }
    }
    
    func listPaths(_ path: String) {
        let handle = consumeExtension(path)
        if handle < 0 {
            print("Failed to get parent directory extension!")
            return
        }
        
        let files = FileManager.default
        let root = URL(filePath: path)
        
        var collected: [String] = []
        
        do {
            let enumerated = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            
            for fileURL in enumerated {
                let resourceValues = try fileURL.resourceValues(forKeys: [.isDirectoryKey])
                if resourceValues.isDirectory == true {
                    collected.append(fileURL.path)
                }
            }
        } catch {
            print("Failed to load enumerate directories!")
        }
        
        for path in collected {
            print(path)
            var buf = [CChar](repeating: 0, count: 512)
            let len = getxattr(path, "com.apple.containermanager.identifier", &buf, 511, 0, 0)
            if len > 0 {
                let bundleID = String(cString: buf)
                print()
                print(bundleID + ": " + path)
                print()
            }
        }
        
        releaseExtension(handle)
    }
    
    func consumeExtension(_ path: String, createDirectory: Bool = false) -> Int64 {
        if sandboxHandle ?? -255 > 0 {
            print("already consumed sandbox token!")
            return sandboxHandle ?? -255
        }
        
        var handle: Int64 = -255
        if path.contains("/var/mobile/Containers/Shared/AppGroup") && ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 26 {
            handle = worse_query(path, "group.cc.forcequit.worse-query", true, createDirectory)
        } else {
            handle = worse_query(path, "group.cc.forcequit.worse-query", false, createDirectory)
        }
        switch handle {
        case -1:
            print("failed to access group!")
        case -2:
            print("failed to resolve functions!")
        case -3:
            print("failed to create query!")
        case -4:
            print("failed to create symlink!")
        case -5:
            print("query rejected!")
        case -6:
            print("kernel refused extension issue!")
        case -255:
            print("target doesn't exist!")
        default:
            print("handle: \(handle)")
        }
        return handle
    }

    func releaseExtension(_ handle: Int64) {
        if handle < 0 {
            print("sandbox extension hasn't been consumed!")
            return
        }
        worse_query_release(handle)
        print("released sandbox extension!")
    }
}

private struct FilesTabView: View {
    private let targets = [
        (name: "Free Fire TH", bundleID: "com.dts.freefireth"),
        (name: "Free Fire MAX", bundleID: "com.dts.freefiremax"),
        (name: "Free Fire VN", bundleID: "com.garena.ffvn")
    ]

    @State private var reports: [AppFileReport] = []
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            List {
                if isLoading && reports.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Đang kiểm tra ứng dụng…")
                    }
                }

                ForEach(reports) { report in
                    Section(report.name) {
                        Label(report.containerStatus, systemImage: report.containerFound ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundStyle(report.containerFound ? .green : .secondary)

                        if report.containerFound {
                            Label(report.accessStatus, systemImage: report.accessGranted ? "lock.open.fill" : "lock.fill")
                                .foregroundStyle(report.accessGranted ? .green : .orange)

                            if report.fileNames.isEmpty {
                                Text(report.documentsStatus)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(report.fileNames, id: \.self) { fileName in
                                    Label(fileName, systemImage: fileName == "Assembly-CSharp-patch.bytes" || fileName == "localConfig.json" ? "doc.fill" : "doc")
                                        .font(.system(.footnote, design: .monospaced))
                                }
                            }
                        }
                    }
                }
            }
            .overlay {
                if reports.isEmpty && !isLoading {
                    ContentUnavailableView("Chưa có dữ liệu", systemImage: "folder", description: Text("Nhấn Làm mới để kiểm tra các game."))
                }
            }
            .navigationTitle("Tệp")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        refresh()
                    } label: {
                        if isLoading {
                            ProgressView()
                        } else {
                            Label("Làm mới", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(isLoading)
                }
            }
            .onAppear {
                if reports.isEmpty { refresh() }
            }
            .refreshable { refresh() }
        }
    }

    private func refresh() {
        guard !isLoading else { return }
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let fileManager = FileManager.default
            var foundReports: [AppFileReport] = []

            for target in targets {
                guard let containerPath = app_container_path_for_bundle_identifier(target.bundleID) else {
                    foundReports.append(AppFileReport(
                        id: target.bundleID,
                        name: target.name,
                        containerFound: false,
                        containerStatus: "Chưa tìm thấy container",
                        accessGranted: false,
                        accessStatus: "Chưa kiểm tra quyền",
                        documentsStatus: "",
                        fileNames: []
                    ))
                    continue
                }

                let handle = worse_query(containerPath, "group.cc.forcequit.worse-query", false, true)
                guard handle > 0 else {
                    foundReports.append(AppFileReport(
                        id: target.bundleID,
                        name: target.name,
                        containerFound: true,
                        containerStatus: "Đã tìm thấy container",
                        accessGranted: false,
                        accessStatus: "Không cấp được quyền đọc",
                        documentsStatus: "",
                        fileNames: []
                    ))
                    continue
                }
                defer { worse_query_release(handle) }

                let documentsURL = URL(fileURLWithPath: containerPath, isDirectory: true)
                    .appendingPathComponent("Documents", isDirectory: true)
                let names = (try? fileManager.contentsOfDirectory(atPath: documentsURL.path))?.sorted() ?? []
                let documentsExists = fileManager.fileExists(atPath: documentsURL.path)
                foundReports.append(AppFileReport(
                    id: target.bundleID,
                    name: target.name,
                    containerFound: true,
                    containerStatus: "Đã tìm thấy container",
                    accessGranted: true,
                    accessStatus: "Đã cấp quyền đọc",
                    documentsStatus: documentsExists ? "Thư mục Documents trống" : "Game chưa tạo thư mục Documents",
                    fileNames: names
                ))
            }

            DispatchQueue.main.async {
                reports = foundReports
                isLoading = false
            }
        }
    }
}

private struct AppFileReport: Identifiable {
    let id: String
    let name: String
    let containerFound: Bool
    let containerStatus: String
    let accessGranted: Bool
    let accessStatus: String
    let documentsStatus: String
    let fileNames: [String]
}
