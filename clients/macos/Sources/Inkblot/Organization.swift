import AppKit

extension Note {
  var searchable: String {
    var text = document.plain
    for tag in assignedTags ?? [] { text += "\n#" + tag }
    for file in attachments { text += "\n" + file.name + "\n" + (file.recognized ?? "") }
    return text
  }
}
extension Library {
  func ancestors(_ id: UUID) -> [Folder] {
    var seen: Set<UUID> = [id]
    var result: [Folder] = []
    var cursor = folders.first { $0.id == id }?.parent
    while let key = cursor, seen.insert(key).inserted,
      let f = folders.first(where: { $0.id == key })
    {
      result.append(f)
      cursor = f.parent
    }
    return result.reversed()
  }
  var validTree: Bool {
    guard folders.first?.parent == nil else { return false }
    let keys = Set(folders.map(\.id))
    return folders.allSatisfy { f in
      guard let p = f.parent else { return true }
      return keys.contains(p) && p != f.id && !ancestors(p).contains { $0.id == f.id }
    }
  }
  func path(_ f: Folder) -> String { (ancestors(f.id) + [f]).map(\.name).joined(separator: " › ") }
  func descendantsList(_ parent: UUID? = nil, hidden: Set<UUID> = []) -> [Folder] {
    let children = Dictionary(grouping: folders, by: \.parent)
    var result = [Folder]()
    var pending = Array((children[parent] ?? []).reversed())
    while let folder = pending.popLast() {
      result.append(folder)
      if !hidden.contains(folder.id), let nested = children[folder.id] {
        pending.append(contentsOf: nested.reversed())
      }
    }
    return result
  }
  @discardableResult mutating func reparent(_ id: UUID, to parent: UUID?) -> Bool {
    guard let i = folders.firstIndex(where: { $0.id == id }), i != 0 else { return false }
    let old = folders[i].parent
    folders[i].parent = parent
    if !validTree {
      folders[i].parent = old
      return false
    }
    return true
  }
}
