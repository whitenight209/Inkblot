// Experimental offline adapters. No container, account, network or input device is opened.
#if DEBUG
  import AVFoundation
  import CloudKit

  enum DraftSync {
    enum Resolution: Equatable { case merged(Note), conflict(local: Note, remote: Note) }
    static func record(_ note: Note) throws -> CKRecord {
      let payload = try JSONEncoder().encode(note)
      guard payload.count <= 750_000 else { throw CocoaError(.fileWriteOutOfSpace) }
      let record = CKRecord(
        recordType: "InkblotDraft", recordID: .init(recordName: note.id.uuidString))
      record["payload"] = payload
      return record
    }
    static func decode(_ record: CKRecord) throws -> Note {
      guard record.recordType == "InkblotDraft", let bytes = record["payload"] as? Data else {
        throw CocoaError(.fileReadCorruptFile)
      }
      let note = try JSONDecoder().decode(Note.self, from: bytes)
      guard record.recordID.recordName == note.id.uuidString else {
        throw CocoaError(.fileReadCorruptFile)
      }
      return note
    }
    static func resolve(base: Note, local: Note, remote: Note) -> Resolution {
      guard local.id == base.id && remote.id == base.id else {
        return .conflict(local: local, remote: remote)
      }
      if local == remote || remote == base { return .merged(local) }
      if local == base { return .merged(remote) }
      return .conflict(local: local, remote: remote)
    }
  }
  enum AudioDraft {
    static func encode(_ buffer: AVAudioPCMBuffer) throws -> Attachment {
      guard buffer.frameLength > 0 else { throw CocoaError(.fileReadCorruptFile) }
      let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".caf")
      defer { try? FileManager.default.removeItem(at: url) }
      do {
        let output = try AVAudioFile(forWriting: url, settings: buffer.format.settings)
        try output.write(from: buffer)
      }
      return Attachment(name: "오디오.caf", data: try Data(contentsOf: url))
    }
  }
#endif
