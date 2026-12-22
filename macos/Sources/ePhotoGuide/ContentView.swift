import SwiftUI

struct ContentView: View {
    @ObservedObject var app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            if app.isSimulated {
                Text(L("Тестовые данные: настоящая медиатека не используется", "Test data: your real library is not used"))
                    .font(.caption).frame(maxWidth: .infinity).padding(4).background(.yellow.opacity(0.3))
            }
            if let mode = app.mode {
                if mode == .folders { FolderBar(app: app) }
                if mode == .folders, app.folders.isEmpty {
                    NoFoldersView(app: app)
                } else {
                    SearchView(model: app.search(for: mode)).id(mode)
                }
            } else {
                WelcomeView(app: app)
            }
        }
        .frame(minWidth: 700, minHeight: 500)
        .toolbar {
            if app.mode != nil {
                Picker(L("Источник", "Source"), selection: $app.mode) {
                    ForEach(AppModel.Mode.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active { Task { await app.library.recheckAccess() } }
        }
    }
}

private struct WelcomeView: View {
    @ObservedObject var app: AppModel

    var body: some View {
        VStack(spacing: 20) {
            Text(L("Где искать?", "Where should we search?")).font(.largeTitle.bold())
            Text(L("Опишите фото или видео словами, и приложение найдёт его. Всё обрабатывается на этом Mac.",
                   "Describe a photo or video in words and the app finds it. Everything is processed on this Mac."))
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(spacing: 10) {
                choice(.library, L("macOS спросит разрешение на доступ", "macOS will ask for permission")) { app.mode = .library }
                choice(.folders, L("Одна или несколько папок на выбор", "Pick one or more folders")) {
                    app.mode = .folders
                    app.chooseFolders()
                }
                choice(.demo, L("Готовый набор фото и видео для пробы", "A small sample set to try out")) { app.mode = .demo }
            }
            .frame(width: 360)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func choice(_ mode: AppModel.Mode, _ detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: mode.symbol).font(.title2).frame(width: 32)
                VStack(alignment: .leading) {
                    Text(mode.title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(8)
        }
    }
}

private struct FolderBar: View {
    @ObservedObject var app: AppModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(app.folders, id: \.self) { folder in
                    HStack(spacing: 4) {
                        Label(folder.lastPathComponent, systemImage: "folder").help(folder.path)
                        Button(L("Убрать папку \(folder.lastPathComponent)", "Remove folder \(folder.lastPathComponent)"),
                               systemImage: "xmark.circle.fill") { app.removeFolder(folder) }
                            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
                }
                if !app.folders.isEmpty {
                    Button(L("Добавить папку…", "Add folder…"), systemImage: "plus") { app.chooseFolders() }
                }
            }
            .padding([.horizontal, .top])
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct NoFoldersView: View {
    @ObservedObject var app: AppModel

    var body: some View {
        ContentUnavailableView {
            Label(L("Папки не выбраны", "No folders selected"), systemImage: "folder.badge.plus")
        } description: {
            Text(L("Приложение читает только те папки, которые вы добавите.", "The app reads only the folders you add."))
        } actions: {
            Button(L("Выбрать папки…", "Choose folders…")) { app.chooseFolders() }.buttonStyle(.borderedProminent)
        }
        .frame(maxHeight: .infinity)
    }
}
