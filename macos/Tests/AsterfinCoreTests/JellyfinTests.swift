import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import AsterfinCore

final class JellyfinTests: XCTestCase {
  func testAddressKeepsReverseProxyPrefixAndRejectsEmbeddedCredentials() throws {
    let server = try Server(address: " https://media.example/jellyfin/// ")
    XCTAssertEqual(try server.endpoint(["Users", "AuthenticateByName"]).absoluteString,
                   "https://media.example/jellyfin/Users/AuthenticateByName")
    XCTAssertThrowsError(try Server(address: "http://media.example"))
    XCTAssertNoThrow(try Server(address: "http://192.168.1.2:8096", allowsHTTP: true))
    XCTAssertThrowsError(try Server(address: "https://u:p@media.example"))
    XCTAssertThrowsError(try Server(address: "https://media.example/?api_key=x"))
    XCTAssertThrowsError(try server.endpoint(["Items", "../escape"]))
    XCTAssertThrowsError(try server.endpoint(["Items", "%2f"]))
  }

  func testLoginAndSearchUseBodyOrHeadersRatherThanQueryCredentials() async throws {
    let server = try Server(address: "https://media.example/base")
    var requests: [URLRequest] = []
    let api = Jellyfin { request in
      requests.append(request)
      if request.httpMethod == "POST" {
        XCTAssertEqual(request.url?.path, "/base/Users/AuthenticateByName")
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(json, ["Username": "synthetic", "Pw": "fixture"])
        XCTAssertNil(request.url?.query)
        return Self.reply(request, "{\"User\":{\"Id\":\"user-id\",\"Name\":\"Viewer\"},\"AccessToken\":\"fixture-token\"}")
      }
      XCTAssertEqual(request.value(forHTTPHeaderField: "X-Emby-Token"), "fixture-token")
      XCTAssertEqual(request.url?.path, "/base/Items")
      let items = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
      XCTAssertEqual(items.first(where: { $0.name == "searchTerm" })?.value, "电影 & 音乐")
      XCTAssertEqual(items.first(where: { $0.name == "startIndex" })?.value, "60")
      XCTAssertFalse(items.contains(where: { $0.value == "fixture-token" }))
      return Self.reply(request, "{\"Items\":[{\"Id\":\"movie-id\",\"Name\":\"Test\",\"Type\":\"Movie\"}]}")
    }
    let session = try await api.signIn(server: server, name: "synthetic", password: "fixture", deviceID: "test-device")
    let results = try await api.items(session, search: "电影 & 音乐", offset: 60)
    XCTAssertEqual(results.map(\.id), ["movie-id"])
    XCTAssertEqual(results.first?.isVideo, true)
    XCTAssertEqual(requests.count, 2)
  }

  func testServerRedirectIsRejectedWithoutFollowingIt() async throws {
    let server = try Server(address: "https://media.example")
    let api = Jellyfin { Self.reply($0, "", status: 302) }
    do {
      _ = try await api.signIn(server: server, name: "name", password: "fixture", deviceID: "device")
      XCTFail("Expected redirect rejection")
    } catch let error as JellyfinFailure {
      XCTAssertEqual(error, .unexpectedRedirect)
    }
  }

  func testCompatibleStreamRequestsSupportedCodecsAndRejectsPathInjection() throws {
    let server = try Server(address: "https://media.example/base")
    let session = Session(server: server, userID: "u", userName: "Viewer", token: "fixture&token", deviceID: "d")
    let api = Jellyfin()
    let url = try api.compatibleStream(session, id: "1234-abcd")
    XCTAssertEqual(url.path, "/base/Videos/1234-abcd/master.m3u8")
    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    XCTAssertEqual(query.first(where: { $0.name == "api_key" })?.value, "fixture&token")
    XCTAssertEqual(query.first(where: { $0.name == "VideoCodec" })?.value, "h264")
    XCTAssertThrowsError(try api.compatibleStream(session, id: "x/../../y"))
  }

  private static func reply(_ request: URLRequest, _ json: String, status: Int = 200) -> (Data, URLResponse) {
    (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
  }
}
