import AppKit
import AsterfinCore
import AVKit
import Security
import SwiftUI

@main
struct AsterfinDesktopApp: App {
  var body: some Scene {
    WindowGroup("星幕") {
      Desktop()
        .frame(minWidth: 720, minHeight: 480)
    }
    .defaultSize(width: 1100, height: 720)
  }
}

private enum Destination: Hashable {
  case home, search, library(MediaItem)
}

@MainActor
private struct Desktop: View {
  private let deviceID = LocalDevice.id
  @State private var session: Session?
  @State private var serverAddress = ""
  @State private var user = ""
  @State private var password = ""
  @State private var allowHTTP = false
  @State private var loggingIn = false
  @State private var selection: Destination? = .home
  @State private var search = ""
  @State private var libraries = [MediaItem]()
  @State private var items = [MediaItem]()
  @State private var galleryParent: MediaItem?
  @State private var detail: MediaItem?
  @State private var message: String?
  @State private var loading = false
  @State private var player: AVPlayer?
  @State private var playingTitle: String?
  @State private var showingPlayer = false
  @State private var requestID: UUID?

  private let jellyfin = Jellyfin()
  private let columns = [GridItem(.adaptive(minimum: 140, maximum: 190), spacing: 18, alignment: .top)]
  private var heading: String {
    if let galleryParent { return galleryParent.name }
    switch selection {
    case .search: return "搜索"
    case let .library(item): return item.name
    default: return "继续观看"
    }
  }

  var body: some View {
    Group {
      if let session { browser(session) }
      else { signInForm }
    }
    .task {
      if session == nil { session = SessionKeychain.read() }
    }
  }

  private var signInForm: some View {
    VStack(alignment: .leading, spacing: 18) {
      Label("星幕", systemImage: "play.rectangle.fill").font(.largeTitle.bold())
      Text("连接 Jellyfin 媒体库").foregroundStyle(.secondary)
      TextField("https://jellyfin.example", text: $serverAddress).textFieldStyle(.roundedBorder)
      TextField("用户名", text: $user).textFieldStyle(.roundedBorder)
      SecureField("密码", text: $password).textFieldStyle(.roundedBorder)
      Toggle("允许 HTTP（仅建议用于局域网，不加密）", isOn: $allowHTTP)
      if let message { Text(message).foregroundStyle(.red) }
      Button(loggingIn ? "正在连接…" : "连接") { Task { await signIn() } }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .disabled(loggingIn || user.isEmpty || password.isEmpty || serverAddress.isEmpty)
    }
    .padding(36)
    .frame(maxWidth: 470, maxHeight: .infinity)
  }

  private func browser(_ session: Session) -> some View {
    NavigationSplitView {
      List(selection: $selection) {
        Section("星幕") {
          Label("继续观看", systemImage: "clock").tag(Destination.home)
          Label("搜索", systemImage: "magnifyingglass").tag(Destination.search)
        }
        Section("媒体库") {
          ForEach(libraries) { item in
            Label(item.name, systemImage: "rectangle.stack").tag(Destination.library(item))
          }
        }
      }
      .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 280)
    } detail: {
      VStack(spacing: 0) {
        if selection == .search {
          TextField("搜索影片、剧集…", text: $search)
            .textFieldStyle(.roundedBorder).padding(24)
        }
        if loading {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let message {
          ContentUnavailableView("暂时无法读取", systemImage: "wifi.exclamationmark",
                                 description: Text(message))
        } else if items.isEmpty {
          ContentUnavailableView(heading, systemImage: selection == .search ? "magnifyingglass" : "film",
                                 description: Text(selection == .search && search.isEmpty ? "输入片名开始搜索" : "没有可显示的内容"))
        } else {
          ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
              ForEach(items) { item in
                Button {
                  if item.isBrowsable { galleryParent = item; detail = nil }
                  else { detail = item }
                } label: {
                  VStack(alignment: .leading, spacing: 7) {
                    Poster(jellyfin: jellyfin, session: session, item: item)
                    Text(item.name).font(.headline).lineLimit(1)
                    if let year = item.year { Text(String(year)).foregroundStyle(.secondary).font(.caption) }
                  }
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.name)
              }
              if items.count >= 60 && items.count.isMultiple(of: 60)
                && (galleryParent != nil || selection != .home) {
                Button("加载更多") { Task { await load(session, append: true) } }
                  .buttonStyle(.bordered)
              }
            }
            .padding(24)
          }
        }
      }
      .navigationTitle(heading)
      .toolbar {
        ToolbarItemGroup {
          if galleryParent != nil {
            Button { galleryParent = nil } label: { Label("返回媒体库", systemImage: "chevron.backward") }
          }
          Button { selection = .search } label: { Label("搜索", systemImage: "magnifyingglass") }
            .keyboardShortcut("f", modifiers: .command)
          Button { Task { await load(session) } } label: { Label("刷新", systemImage: "arrow.clockwise") }
            .keyboardShortcut("r", modifiers: .command)
          Menu {
            Button("退出登录", role: .destructive) { signOut() }
          } label: {
            Label(session.userName, systemImage: "person.crop.circle")
          }
        }
      }
    }
    .task(id: session.token) {
      do {
        let result = try await jellyfin.libraries(session)
        if !Task.isCancelled { libraries = result }
      } catch {
        if !Task.isCancelled { message = readable(error) }
      }
    }
    .onChange(of: selection) { _, _ in galleryParent = nil; detail = nil }
    .task(id: LoadKey(selection: selection, parent: galleryParent?.id, query: search)) {
      if selection == .search {
        do { try await Task.sleep(for: .milliseconds(300)) }
        catch { return }
      }
      await load(session)
    }
    .sheet(item: $detail) { item in
      VStack(alignment: .leading, spacing: 14) {
        Text(item.name).font(.title.bold())
        if let year = item.year { Text(String(year)).foregroundStyle(.secondary) }
        if let overview = item.overview { ScrollView { Text(overview) }.frame(maxHeight: 250) }
        HStack {
          if item.isVideo {
            Button("播放") {
              detail = nil
              if let url = try? jellyfin.compatibleStream(session, id: item.id) {
                player = AVPlayer(url: url)
                playingTitle = item.name
                showingPlayer = true
              }
            }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
          }
          Button("关闭") { detail = nil }
        }
      }
      .padding(24).frame(minWidth: 420)
    }
    .sheet(isPresented: $showingPlayer, onDismiss: { player?.pause(); player = nil }) {
      VStack(spacing: 0) {
        HStack {
          Text(playingTitle ?? "播放").font(.headline)
          Spacer()
          Button("关闭") { showingPlayer = false }.keyboardShortcut(.cancelAction)
        }.padding(12)
        VideoPlayer(player: player)
          .frame(minWidth: 600, minHeight: 350)
          .onAppear { player?.play() }
          .accessibilityLabel("视频播放器")
      }
    }
  }

  private func signIn() async {
    loggingIn = true
    message = nil
    defer { loggingIn = false; password = "" }
    do {
      let server = try Server(address: serverAddress, allowsHTTP: allowHTTP)
      let connected = try await jellyfin.signIn(server: server, name: user, password: password, deviceID: deviceID)
      SessionKeychain.save(connected)
      session = connected
    } catch { message = readable(error) }
  }

  private func load(_ active: Session, append: Bool = false) async {
    let request = UUID()
    requestID = request
    if !append { loading = true; items = [] }
    message = nil
    defer { if requestID == request { loading = false } }
    do {
      let result: [MediaItem]
      let offset = append ? items.count : 0
      if let galleryParent {
        result = try await jellyfin.items(active, parent: galleryParent.id, offset: offset)
      } else {
        switch selection {
        case let .library(item):
          result = try await jellyfin.items(active, parent: item.id, offset: offset)
        case .search:
          let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
          result = term.isEmpty ? [] : try await jellyfin.items(active, search: term, offset: offset)
        default: result = try await jellyfin.resume(active)
        }
      }
      if requestID == request && !Task.isCancelled { items += result }
    } catch {
      if requestID == request && !Task.isCancelled { message = readable(error) }
    }
  }

  private func signOut() {
    SessionKeychain.remove()
    requestID = nil
    session = nil
    player?.pause(); player = nil; showingPlayer = false
    detail = nil; galleryParent = nil
    libraries = []; items = []; selection = .home; search = ""; message = nil
  }

  private func readable(_ error: Error) -> String {
    // URLSession error descriptions may include a token-bearing URL.
    (error as? JellyfinFailure)?.errorDescription ?? "连接失败，请检查网络和服务器地址。"
  }
}

private struct LoadKey: Hashable {
  let selection: Destination?
  let parent: String?
  let query: String
}

private struct Poster: View {
  let jellyfin: Jellyfin
  let session: Session
  let item: MediaItem
  @State private var image: NSImage?

  var body: some View {
    Rectangle()
      .fill(.quaternary)
      .aspectRatio(2 / 3, contentMode: .fit)
      .overlay {
        GeometryReader { geometry in
          if let image {
            Image(nsImage: image).resizable().scaledToFill()
              .frame(width: geometry.size.width, height: geometry.size.height)
          } else {
            Image(systemName: "film")
              .font(.title2).foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
      }
      .clipShape(.rect(cornerRadius: 10))
      .accessibilityHidden(true)
      .task(id: item.id) {
        image = nil
        guard item.imageTags?["Primary"] != nil else { return }
        if let data = try? await jellyfin.poster(session, id: item.id), !Task.isCancelled {
          image = NSImage(data: data)
        }
      }
  }
}

private enum LocalDevice {
  static let id: String = {
    let key = "asterfin-device-id"
    if let known = UserDefaults.standard.string(forKey: key) { return known }
    let fresh = UUID().uuidString
    UserDefaults.standard.set(fresh, forKey: key)
    return fresh
  }()
}

private enum SessionKeychain {
  private static var query: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "app.bluuuue.asterfin.mac",
     kSecAttrAccount as String: "jellyfin-session"]
  }

  static func read() -> Session? {
    var q = query
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
          let data = result as? Data else { return nil }
    return try? JSONDecoder().decode(Session.self, from: data)
  }

  static func save(_ session: Session) {
    guard let data = try? JSONEncoder().encode(session) else { return }
    let attributes: [String: Any] = [kSecValueData as String: data]
    let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      let entry = query.merging(attributes) { a, _ in a }
      _ = SecItemAdd(entry as CFDictionary, nil)
    }
  }

  static func remove() { SecItemDelete(query as CFDictionary) }
}
