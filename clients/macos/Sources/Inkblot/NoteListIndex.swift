import Foundation

// In-memory only. Switching folders must not parse the entire library again.
// Each rebuild reuses tag and smart-folder membership for unchanged notes.
final class NoteListIndex {
  private struct Membership {
    let note: Note
    let tags: Set<String>
    let smart: [UUID]
  }
  private var byID = [UUID: Note]()
  func matching(_ ids: [UUID], trash: Bool) -> [Note] {
    ids.compactMap { id in
      guard let note = byID[id], (note.deleted != nil) == trash else { return nil }
      return note
    }
  }
  private var membership = [UUID: Membership]()
  private var groups = [Scope: [Note]]()
  private var rules = [Smart]()
  private var lastQuery: (scope: Scope, text: String, alphabetical: Bool, notes: [Note])?
  typealias Section = (name: String, notes: [Note])
  private var grouped: (count: Int, sections: [Section])?
  // Only the visible prefix of the current results is grouped. Selection alone
  // does not change the query, calendar day or visible row count.
  func sections(for prefix: ArraySlice<Note>, cache: Bool = true, group: (Note) -> String)
    -> [Section]
  {
    if cache, let grouped, grouped.count == prefix.count { return grouped.sections }
    var sections = [Section]()
    for note in prefix {
      let key = group(note)
      if sections.last?.name != key { sections.append((key, [])) }
      sections[sections.count - 1].notes.append(note)
    }
    if cache { grouped = (prefix.count, sections) }
    return sections
  }

  private var day: DateInterval?
  private var zone: TimeZone?
  private(set) var tags = [String]()
  private var tagCounts = [String: Int]()
  private var stale = true
  private var previews = [UUID: [String]]()
  func lines(for note: Note) -> [String] {
    guard let entry = membership[note.id], entry.note.document == note.document else { return note.lines }
    if let lines = previews[note.id] { return lines }
    let lines = note.lines
    previews[note.id] = lines
    return lines
  }

  func invalidate() { stale = true }

  func refresh(_ db: Library, now: Date = Date()) {
    let calendar = Calendar.current
    let sameDay = day.map { $0.start <= now && now < $0.end } == true && zone == calendar.timeZone
    guard stale || !sameDay else { return }
    let reuse = sameDay && rules == db.smart
    var fresh = [UUID: Membership]()
    tagCounts.removeAll(keepingCapacity: true)
    byID.removeAll(keepingCapacity: true)
    groups.removeAll(keepingCapacity: true)
    grouped = nil
    lastQuery = nil
    for note in db.notes {
      byID[note.id] = note
      if note.deleted != nil {
        groups[.trash, default: []].append(note)
        continue
      }
      let entry: Membership
      if reuse, let old = membership[note.id], old.note == note {
        entry = old
      } else {
        entry = Membership(
          note: note, tags: note.tags,
          smart: db.smart.compactMap { $0.matches(note, now: now) ? $0.id : nil })
      }
      fresh[note.id] = entry
      groups[.all, default: []].append(note)
      groups[.folder(note.folder), default: []].append(note)
      for id in entry.smart { groups[.smart(id), default: []].append(note) }
      for tag in entry.tags { tagCounts[tag, default: 0] += 1 }
    }
    previews = previews.filter { key, _ in
      guard let current = fresh[key], let previous = membership[key] else { return false }
      return current.note.document == previous.note.document
    }
    membership = fresh
    tags = tagCounts.keys.sorted()
    rules = db.smart
    day = calendar.dateInterval(of: .day, for: now)
    zone = calendar.timeZone
    stale = false
  }

  func count(_ scope: Scope) -> Int {
    if case .tag(let tag) = scope { return tagCounts[tag] ?? 0 }
    if case .tags = scope { return membership.values.count { scope.matchesTags($0.tags) } }
    return groups[scope]?.count ?? 0
  }

  func results(_ scope: Scope, query: String, alphabetical: Bool) -> [Note] {
    if let lastQuery, lastQuery.scope == scope, lastQuery.text == query,
      lastQuery.alphabetical == alphabetical
    {
      return lastQuery.notes
    }
    let words = query.split(whereSeparator: \.isWhitespace)
    let candidates: [Note]
    if !words.isEmpty {
      // Search spans all live folders, or only deleted notes when in Trash.
      candidates = (groups[scope == .trash ? .trash : .all] ?? []).filter { n in
        let text = n.searchable
        return words.allSatisfy { text.localizedStandardContains(String($0)) }
      }
    } else if !scope.selectedTags.isEmpty {
      candidates = (groups[.all] ?? []).filter { scope.matchesTags(membership[$0.id]?.tags ?? []) }
    } else {
      candidates = groups[scope] ?? []
    }
    let notes = Library.ordered(candidates, alphabetical: alphabetical)
    grouped = nil
    lastQuery = (scope, query, alphabetical, notes)
    return notes
  }
}
