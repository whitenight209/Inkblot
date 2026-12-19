import CryptoKit
import Foundation
import Testing

@testable import Inkblot

struct UpdateTests {
  @Test func versions() throws {
    let info = ReleaseInfo(tag_name: "v0.0.10", draft: false, prerelease: false, assets: [])
    #expect(try info.newer(than: "0.0.9"))
    #expect(try !info.newer(than: "0.0.10"))
    #expect(try !info.newer(than: "0.1.0"))
    #expect(throws: UpdateError.self) { try info.asset(".sig") }
    for tag in ["v1.2", "v01.0.0", "v1.-1.3", "v1.2.3-beta", "v../3.1.2", "v1.2.3/"] {
      #expect(throws: UpdateError.self) {
        try ReleaseInfo(tag_name: tag, draft: false, prerelease: false, assets: []).newer(
          than: "0.0.2")
      }
    }
    for draft in [false, true] {
      #expect(throws: UpdateError.self) {
        try ReleaseInfo(tag_name: "v1.2.3", draft: draft, prerelease: !draft, assets: []).newer(
          than: "0.0.2")
      }
    }
  }

  @Test func signature() throws {
    let key = Curve25519.Signing.PrivateKey()
    let bytes = Data("ZIP".utf8)
    let sig = try key.signature(for: bytes)
    try UpdateFeed.authenticate(bytes, sig, key.publicKey.rawRepresentation)
    #expect(throws: UpdateError.self) {
      try UpdateFeed.authenticate(bytes + Data([1]), sig, key.publicKey.rawRepresentation)
    }
    #expect(throws: UpdateError.self) {
      try UpdateFeed.authenticate(bytes, sig, UpdateFeed.publicKey)
    }
  }

  @Test func bundleSwap() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let path = env["INKBLOT_UPDATE_TEST_ZIP"],
      let version = env["INKBLOT_UPDATE_TEST_VERSION"]
    else { return }
    let url = URL(fileURLWithPath: path)
    let zip = try Data(contentsOf: url)
    try UpdateFeed.authenticate(
      zip, Data(contentsOf: url.appendingPathExtension("sig")), UpdateFeed.publicKey)
    if env["INKBLOT_UPDATE_TEST_LIVE"] == "1" {
      let latest = try await UpdateFeed.latest(current: "0.0.1")
      let info = try #require(latest)
      #expect(info.version == version)
      let ready = try await UpdateFeed.prepare(info)
      #expect(ready.zip.elementsEqual(zip))
    }
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
      UUID().uuidString)
    let app = dir.appendingPathComponent("Inkblot.app")
    try fm.createDirectory(at: app, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let marker = app.appendingPathComponent("original")
    try Data([1]).write(to: marker)
    #expect(throws: UpdateError.self) { try UpdateFeed.unpack(zip, version: "9.9.9", app: app) }
    #expect(fm.fileExists(atPath: marker.path))
    let stage = try UpdateFeed.unpack(zip, version: version, app: app)
    defer { stage.cleanup() }
    try stage.swap()
    #expect(fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/Inkblot").path))
    try stage.swap()
    #expect(try Data(contentsOf: marker) == Data([1]))
  }
}
