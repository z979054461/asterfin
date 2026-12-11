import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum JellyfinFailure: Error, LocalizedError, Equatable {
  case invalidAddress, invalidIdentifier, invalidResponse, unexpectedRedirect
  case status(Int)

  public var errorDescription: String? {
    switch self {
    case .invalidAddress: return "请输入有效的 Jellyfin 地址。未启用 HTTP 时仅接受 HTTPS。"
    case .invalidIdentifier: return "服务器返回了无效的媒体标识。"
    case .invalidResponse: return "服务器没有返回可用数据。"
    case .unexpectedRedirect: return "服务器尝试跳转，请直接填写最终地址。"
    case .status(401), .status(403): return "登录失败或会话已失效。"
    case let .status(code): return "服务器返回 HTTP \(code)。"
    }
  }
}

public struct Server: Codable, Equatable {
  public let url: URL

  public init(address: String, allowsHTTP: Bool = false) throws {
    guard var c = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
          let host = c.host, !host.isEmpty,
          c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
          let scheme = c.scheme?.lowercased(),
          scheme == "https" || (allowsHTTP && scheme == "http")
    else { throw JellyfinFailure.invalidAddress }
    c.scheme = scheme
    while c.percentEncodedPath.hasSuffix("/") { c.percentEncodedPath.removeLast() }
    guard let url = c.url else { throw JellyfinFailure.invalidAddress }
    self.url = url
  }

  public func endpoint(_ path: [String], query: [URLQueryItem] = []) throws -> URL {
    let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
    guard !path.isEmpty, path.allSatisfy({
      !$0.isEmpty && $0 != "." && $0 != ".."
        && $0.unicodeScalars.allSatisfy { allowed.contains($0) }
    }), var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { throw JellyfinFailure.invalidIdentifier }
    c.percentEncodedPath += "/" + path.joined(separator: "/")
    c.queryItems = query.isEmpty ? nil : query
    guard let result = c.url else { throw JellyfinFailure.invalidAddress }
    return result
  }
}

public struct MediaItem: Codable, Identifiable, Hashable {
  public let id: String
  public let name: String
  public let kind: String?
  public let year: Int?
  public let overview: String?
  public let imageTags: [String: String]?

  public var isVideo: Bool {
    switch kind {
    case "Movie", "Episode", "Video", "MusicVideo": return true
    default: return false
    }
  }

  public var isBrowsable: Bool {
    switch kind {
    case "Series", "Season", "BoxSet", "CollectionFolder", "Folder", "Playlist": return true
    default: return false
    }
  }

  enum CodingKeys: String, CodingKey {
    case id = "Id", name = "Name", kind = "Type", year = "ProductionYear"
    case overview = "Overview", imageTags = "ImageTags"
  }
}

public struct Session: Codable {
  public let server: Server
  public let userID: String
  public let userName: String
  public let token: String
  public let deviceID: String
}

public final class Jellyfin {
  public typealias Transport = (URLRequest) async throws -> (Data, URLResponse)
  private let send: Transport

  public init(transport: Transport? = nil) {
    if let transport { send = transport }
    else {
      let urlSession = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
      send = { request in try await urlSession.data(for: request) }
    }
  }

  public func signIn(server: Server, name: String, password: String, deviceID: String) async throws -> Session {
    let body = try JSONEncoder().encode(SignInBody(Username: name, Pw: password))
    var request = try makeRequest(server: server, path: ["Users", "AuthenticateByName"], deviceID: deviceID)
    request.httpMethod = "POST"
    request.httpBody = body
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let reply = try await decode(SignInReply.self, from: request)
    guard !reply.AccessToken.isEmpty, !reply.User.Id.isEmpty else { throw JellyfinFailure.invalidResponse }
    return Session(server: server, userID: reply.User.Id, userName: reply.User.Name ?? name,
                   token: reply.AccessToken, deviceID: deviceID)
  }

  public func libraries(_ session: Session) async throws -> [MediaItem] {
    try await list(session, path: ["Users", session.userID, "Views"])
  }

  public func resume(_ session: Session) async throws -> [MediaItem] {
    try await list(session, path: ["Items", "Resume"], query: [
      .init(name: "userId", value: session.userID), .init(name: "mediaTypes", value: "Video"),
      .init(name: "fields", value: "Overview"), .init(name: "limit", value: "18"),
    ])
  }

  public func items(_ session: Session, parent: String? = nil, search: String? = nil, offset: Int = 0) async throws -> [MediaItem] {
    var query: [URLQueryItem] = [
      .init(name: "userId", value: session.userID), .init(name: "limit", value: "60"),
      .init(name: "startIndex", value: String(max(0, offset))),
      .init(name: "fields", value: "Overview"),
    ]
    if let parent { query.append(.init(name: "parentId", value: parent)) }
    if let search, !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      query.append(.init(name: "searchTerm", value: search))
      query.append(.init(name: "recursive", value: "true"))
      query.append(.init(name: "includeItemTypes", value: "Movie,Series,Episode,Video"))
    }
    return try await list(session, path: ["Items"], query: query)
  }

  /// Poster bytes stay within the authenticated session and never put the token in image URLs.
  public func poster(_ session: Session, id: String) async throws -> Data {
    let request = try makeRequest(server: session.server, path: ["Items", id, "Images", "Primary"],
                                  query: [.init(name: "maxWidth", value: "360")],
                                  deviceID: session.deviceID, token: session.token)
    return try await response(for: request)
  }

  /// Initial AVFoundation path. Its ephemeral URL is not persisted or written to app logs.
  public func compatibleStream(_ session: Session, id: String) throws -> URL {
    try session.server.endpoint(["Videos", id, "master.m3u8"], query: [
      .init(name: "api_key", value: session.token),
      .init(name: "DeviceId", value: session.deviceID),
      .init(name: "VideoCodec", value: "h264"),
      .init(name: "AudioCodec", value: "aac"),
      .init(name: "VideoBitrate", value: "12000000"),
      .init(name: "AudioBitrate", value: "192000"),
      .init(name: "MaxWidth", value: "1920"),
    ])
  }

  private func list(_ session: Session, path: [String], query: [URLQueryItem] = []) async throws -> [MediaItem] {
    let request = try makeRequest(server: session.server, path: path, query: query,
                                  deviceID: session.deviceID, token: session.token)
    return try await decode(ItemsReply.self, from: request).Items
  }

  private func makeRequest(server: Server, path: [String], query: [URLQueryItem] = [],
                           deviceID: String, token: String? = nil) throws -> URLRequest {
    let safeDevice = deviceID.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    var request = URLRequest(url: try server.endpoint(path, query: query), timeoutInterval: 15)
    request.setValue("MediaBrowser Client=\"Asterfin\", Device=\"Mac\", DeviceId=\"\(safeDevice)\", Version=\"0.1.0\"",
                     forHTTPHeaderField: "Authorization")
    if let token { request.setValue(token, forHTTPHeaderField: "X-Emby-Token") }
    return request
  }

  private func response(for request: URLRequest) async throws -> Data {
    let (data, reply) = try await send(request)
    guard let http = reply as? HTTPURLResponse else { throw JellyfinFailure.invalidResponse }
    if (300..<400).contains(http.statusCode) { throw JellyfinFailure.unexpectedRedirect }
    guard (200..<300).contains(http.statusCode) else { throw JellyfinFailure.status(http.statusCode) }
    return data
  }

  private func decode<T: Decodable>(_ type: T.Type, from request: URLRequest) async throws -> T {
    try JSONDecoder().decode(type, from: await response(for: request))
  }
}

private struct SignInBody: Encodable { let Username: String; let Pw: String }
private struct SignInReply: Decodable {
  struct Profile: Decodable { let Id: String; let Name: String? }
  let User: Profile
  let AccessToken: String
}
private struct ItemsReply: Decodable { let Items: [MediaItem] }

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(_ session: URLSession, task: URLSessionTask,
                  willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                  completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }
}
