import AVKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct AIEditorApp: App {
    var body: some Scene {
        WindowGroup { EditorScreen().preferredColorScheme(.dark) }
    }
}

private struct FileStamp: Codable, Equatable {
    let size: Int
    let modified: Date

    init?(_ url: URL) {
        guard let info = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = info.fileSize, let modified = info.contentModificationDate else { return nil }
        self.size = size
        self.modified = modified
    }
}

private struct Checkpoint: Codable {
    let stamp: FileStamp
    let scenes: [Candidate]
}

private struct Project: Codable {
    var bookmark: Data?
    var duration = 60
    var style = EditingStyle.cinematic
    var customShotSeconds: Double?
    var aspect = Aspect.horizontal
    var resolution = 1080
    var fps = 30
    var rejected: Set<Candidate> = []
    var cuts: [Cut] = []
    var checkpoints: [URL: Checkpoint] = [:]
    var cacheVersion = 1
}

@MainActor
private final class EditorModel: ObservableObject {
    @Published private(set) var project = Project()
    @Published private(set) var folder: URL?
    @Published private(set) var library: [URL] = []
    @Published private(set) var scenes: [Candidate] = []
    @Published private(set) var errors: [String] = []
    @Published private(set) var status = "Selecione uma pasta no app Arquivos para começar."
    @Published private(set) var progress: Double?
    @Published private(set) var busy = false
    @Published private(set) var pausing = false
    @Published private(set) var canResume = false
    @Published private(set) var output: URL?
    @Published private(set) var player: AVPlayer?
    @Published var message: String?
    private var task: Task<Void, Never>?
    private let projectURL = URL.applicationSupportDirectory.appending(path: "AIEditor/projeto.json")

    init() {
        if let data = try? Data(contentsOf: projectURL),
           let saved = try? JSONDecoder().decode(Project.self, from: data), saved.cacheVersion == 1 {
            project = saved
        }
        if let bookmark = project.bookmark {
            var stale = false
            if let restored = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI],
                                       relativeTo: nil, bookmarkDataIsStale: &stale), !stale {
                folder = restored
                status = "Pasta restaurada. Você pode retomar a edição."
                canResume = true
                scenes = project.checkpoints.values.flatMap(\.scenes)
                library = project.checkpoints.keys.sorted { $0.path < $1.path }
            } else {
                status = "Selecione novamente a pasta para restaurar o acesso."
            }
        }
    }

    func select(_ url: URL) {
        guard !busy else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if folder != url && (!project.checkpoints.isEmpty && !project.checkpoints.keys.contains {
            $0.standardizedFileURL.path.hasPrefix(url.standardizedFileURL.path + "/")
        }) {
            project.checkpoints = [:]
            project.rejected = []
        }
        project.bookmark = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil,
                                                 relativeTo: nil)
        folder = url
        library = []
        scenes = []
        errors = []
        invalidateEdit()
        canResume = false
        status = "Pasta selecionada. Escolha o estilo e a duração."
        save()
    }

    func setting<T>(_ key: WritableKeyPath<Project, T>, _ value: T) {
        guard !busy else { return }
        project[keyPath: key] = value
        if (key as AnyKeyPath) == (\Project.style as AnyKeyPath),
           [.reels, .shorts].contains(project.style) {
            project.aspect = .vertical
        }
        invalidateEdit()
        save()
    }

    func toggle(_ candidate: Candidate) {
        guard !busy else { return }
        if !project.rejected.insert(candidate).inserted { project.rejected.remove(candidate) }
        invalidateEdit()
        save()
    }

    func pause() {
        guard busy else { return }
        pausing = true
        status = "Pausando…"
        task?.cancel()
    }

    func run() {
        guard let folder, !busy else { return }
        busy = true
        canResume = false
        pausing = false
        task = Task { await process(folder) }
    }

    private func process(_ folder: URL) async {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer {
            if scoped { folder.stopAccessingSecurityScopedResource() }
            busy = false
            pausing = false
            progress = nil
            task = nil
        }
        do {
            errors = []
            status = "Catalogando a pasta…"
            let catalogTask = Task.detached(priority: .userInitiated) { try Analyzer.catalog(folder) }
            let files = try await withTaskCancellationHandler {
                try await catalogTask.value
            } onCancel: { catalogTask.cancel() }
            try Task.checkCancellation()
            library = files
            guard !files.isEmpty else {
                scenes = []
                invalidateEdit()
                save()
                status = "Nenhum vídeo MP4 ou MOV encontrado."
                return
            }
            let currentFiles = Set(files)
            project.checkpoints = project.checkpoints.filter { currentFiles.contains($0.key) }
            scenes = []
            for (index, file) in files.enumerated() {
                try Task.checkCancellation()
                progress = Double(index) / Double(files.count)
                status = "Analisando \(index + 1) de \(files.count) · \(file.lastPathComponent)"
                let stamp = FileStamp(file)
                if let stamp, let previous = project.checkpoints[file], previous.stamp == stamp {
                    scenes += previous.scenes
                    continue
                }
                project.checkpoints.removeValue(forKey: file)
                do {
                    let found = try await Analyzer.analyze(file)
                    try Task.checkCancellation()
                    scenes += found
                    if let stamp, stamp == FileStamp(file) {
                        project.checkpoints[file] = Checkpoint(stamp: stamp, scenes: found)
                    }
                    if found.isEmpty { errors.append("\(file.lastPathComponent) · nenhum trecho disponível") }
                    save()
                } catch {
                    try Task.checkCancellation()
                    errors.append("\(file.lastPathComponent) · \(error.localizedDescription)")
                }
            }

            invalidateEdit()
            project.cuts = Planner.makeCuts(from: scenes, seconds: Double(project.duration),
                                             style: project.style, rejected: project.rejected,
                                             customShotSeconds: project.customShotSeconds ?? 4.5)
            save()
            guard !project.cuts.isEmpty else {
                status = "Nenhum trecho disponível para montar a edição."
                return
            }
            progress = nil
            status = "Renderizando a edição em MP4…"
            let options = ExportOptions(aspect: project.aspect, resolution: project.resolution, fps: project.fps)
            let rendered = try await Renderer.render(project.cuts, options: options)
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: rendered)
                throw CancellationError()
            }
            output = rendered
            player = AVPlayer(url: rendered)
            let duration = project.cuts.reduce(0) { $0 + $1.duration }
            status = duration < Double(project.duration) - 0.1
                ? "Edição pronta com \(duration.formatted(.number.precision(.fractionLength(1)))) s de material disponível."
                : "Edição pronta para conferir e exportar."
        } catch is CancellationError {
            canResume = true
            status = "Processamento pausado. Os vídeos já analisados foram salvos."
        } catch {
            canResume = true
            if Task.isCancelled {
                status = "Processamento pausado. Os vídeos já analisados foram salvos."
            } else {
                status = "Processamento interrompido."
                message = error.localizedDescription
            }
        }
    }

    private func invalidateEdit() {
        player?.pause()
        player = nil
        if let output { try? FileManager.default.removeItem(at: output) }
        output = nil
        project.cuts = []
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: projectURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(project)
            try data.write(to: projectURL, options: .atomic)
        } catch {
            message = "Falha ao salvar o projeto: \(error.localizedDescription)"
        }
    }
}

private enum Panel: String, CaseIterable, Identifiable {
    case edit = "Editor automático"
    case library = "Biblioteca de vídeos"
    case scenes = "Melhores cenas"
    case timeline = "Timeline"
    case export = "Exportação"
    var id: Self { self }

    var icon: String {
        switch self {
        case .edit: "wand.and.stars"
        case .library: "film.stack"
        case .scenes: "star"
        case .timeline: "timeline.selection"
        case .export: "square.and.arrow.up"
        }
    }
}

private struct EditorScreen: View {
    @StateObject private var model = EditorModel()
    @State private var panel: Panel? = .edit
    @State private var pickingFolder = false
    private let tint = Color(red: 0.63, green: 0.85, blue: 1)

    var body: some View {
        NavigationSplitView {
            List(Panel.allCases, selection: $panel) { item in
                NavigationLink(value: item) { Label(item.rawValue, systemImage: item.icon) }
            }
            .navigationTitle("AI Editor")
            .safeAreaInset(edge: .bottom) {
                Button { pickingFolder = true } label: {
                    Label("Selecionar pasta", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
                .disabled(model.busy)
                .padding()
            }
        } detail: {
            Group {
                switch panel ?? .edit {
                case .edit: editor
                case .library: library
                case .scenes: bestScenes
                case .timeline: timeline
                case .export: result
                }
            }
            .navigationTitle((panel ?? .edit).rawValue)
        }
        .tint(tint)
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                model.select(url)
                panel = .edit
            case .failure(let error): model.message = error.localizedDescription
            }
        }
        .alert("AI Editor", isPresented: Binding(get: { model.message != nil },
                                                 set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
    }

    private var editor: some View {
        Form {
            Section("Origem") {
                Button { pickingFolder = true } label: {
                    Label(model.folder?.lastPathComponent ?? "Selecionar pasta", systemImage: "externaldrive")
                }
                .disabled(model.busy)
            }
            Section("Edição") {
                LabeledContent("Duração em segundos") {
                    TextField("60", value: Binding(
                        get: { model.project.duration },
                        set: { model.setting(\.duration, min(1800, max(1, $0))) }
                    ), format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("Duração em segundos")
                }
                Picker("Estilo", selection: binding(\.style)) {
                    ForEach(EditingStyle.allCases) { Text($0.rawValue).tag($0) }
                }
                if model.project.style == .custom {
                    Stepper(value: Binding(
                        get: { model.project.customShotSeconds ?? 4.5 },
                        set: { model.setting(\.customShotSeconds, $0) }
                    ), in: 1...30, step: 0.5) {
                        Text("Tempo por corte · \((model.project.customShotSeconds ?? 4.5).formatted()) s")
                    }
                }
                Picker("Proporção", selection: binding(\.aspect)) {
                    ForEach(Aspect.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Resolução", selection: binding(\.resolution)) {
                    Text("Full HD").tag(1080)
                    Text("4K").tag(2160)
                }
                Picker("Taxa de quadros", selection: binding(\.fps)) {
                    ForEach([24, 25, 30, 50, 60], id: \.self) { Text("\($0) fps").tag($0) }
                }
            }
            .disabled(model.busy)
            Section {
                if model.busy {
                    Button("Pausar", systemImage: "pause") { model.pause() }.disabled(model.pausing)
                    if let progress = model.progress { ProgressView(value: progress) } else { ProgressView() }
                } else {
                    Button(model.canResume ? "Retomar edição" : "Editar automaticamente",
                           systemImage: "wand.and.stars") { model.run() }
                    .disabled(model.folder == nil)
                }
                Text(model.status).foregroundStyle(.secondary)
                if model.output != nil {
                    Button("Conferir vídeo", systemImage: "play.rectangle") { panel = .export }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var library: some View {
        List {
            ForEach(model.library, id: \.self) { url in
                Label(url.lastPathComponent, systemImage: "film")
            }
            if !model.errors.isEmpty {
                Section("Arquivos com problemas") {
                    ForEach(Array(model.errors.enumerated()), id: \.offset) { _, error in Text(error) }
                }
            }
        }
        .overlay { if model.library.isEmpty { ContentUnavailableView("Nenhum vídeo catalogado", systemImage: "film") } }
    }

    private var bestScenes: some View {
        List(model.scenes.sorted { $0.score > $1.score }, id: \.self) { scene in
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(scene.url.lastPathComponent)
                    Text(([time(scene.start)] + scene.labels.prefix(3)).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(Int(scene.score.rounded()))/100").monospacedDigit()
                Button(model.project.rejected.contains(scene) ? "Reincluir" : "Excluir") { model.toggle(scene) }
                    .buttonStyle(.bordered)
                    .disabled(model.busy)
            }
        }
        .overlay { if model.scenes.isEmpty { ContentUnavailableView("Nenhuma cena analisada", systemImage: "star") } }
    }

    private var timeline: some View {
        List(Array(model.project.cuts.enumerated()), id: \.offset) { index, cut in
            HStack {
                Text("\(index + 1)").monospacedDigit().foregroundStyle(tint)
                Text(cut.url.lastPathComponent)
                Spacer()
                Text("\(time(cut.start)) – \(time(cut.start + cut.duration))")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .overlay { if model.project.cuts.isEmpty { ContentUnavailableView("Nenhuma montagem", systemImage: "timeline.selection") } }
    }

    private var result: some View {
        VStack(spacing: 20) {
            if let player = model.player, let output = model.output {
                VideoPlayer(player: player)
                    .background(.black)
                    .clipShape(.rect(cornerRadius: 12))
                ShareLink(item: output) { Label("Exportar MP4", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            } else {
                ContentUnavailableView("Nenhum vídeo renderizado", systemImage: "play.rectangle",
                                       description: Text("Monte uma edição para pré-visualizar e exportar."))
            }
        }
        .padding()
    }

    private func binding<T>(_ key: WritableKeyPath<Project, T>) -> Binding<T> {
        Binding(get: { model.project[keyPath: key] }, set: { model.setting(key, $0) })
    }

    private func time(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
