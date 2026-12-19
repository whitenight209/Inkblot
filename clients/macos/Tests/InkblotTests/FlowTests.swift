import SwiftUI
import Testing

@testable import Inkblot

struct FlowTests {
  @Test func sharedReview() throws {
    let graph = FlowLayout(try #require(FlowEdge.parse(Embed.starter(.diagram).detail)))
    #expect(graph.names == ["제안", "검토", "승인", "수정"])
    #expect(graph.links.count == 3)
    let review = try #require(graph.frames["검토"])
    #expect(review.minX > graph.frames["제안"]!.maxX)
    for name in ["승인", "수정"] {
      let end = graph.frames[name]!
      #expect(review.maxX < end.minX)
      let path = graph.arrow(FlowEdge(from: "검토", to: name))
      #expect(path.boundingRect.minX == review.maxX)
      #expect(path.boundingRect.maxX == end.minX)
    }
  }
  @Test func reorderedJoin() throws {
    let graph = FlowLayout(try #require(FlowEdge.parse("B -> C -> D\nA -> B\nA -> E -> C")))
    #expect(graph.names.count == 5)
    #expect(graph.levels == ["A": 0, "B": 1, "E": 1, "C": 2, "D": 3])
    #expect(!graph.frames["E"]!.intersects(graph.frames["B"]!))
  }
  @Test func cyclesAndIndependentNodes() throws {
    let graph = FlowLayout(try #require(FlowEdge.parse("A -> B -> A\nC -> C\nD -> E")))
    #expect(graph.names.count == 5)
    #expect(graph.links.count == 4)
    for edge in graph.links {
      let path = graph.arrow(edge)
      #expect(!path.isEmpty)
      #expect(CGRect(origin: .zero, size: graph.size).contains(path.boundingRect))
    }
  }
  @Test func originalSource() throws {
    let old =
      #":::inkblot-block {"address":"","detail":"제안 -> 검토\n검토 -> 승인\n검토 -> 수정","kind":"다이어그램","option":"","title":"다이어그램"}"#
    let raw = "위\n---\n" + old + "\n```\n---\n```\n아래"
    let doc = RichDocument(raw)
    #expect(doc.rows.compactMap(\.embed).map(\.kind) == [.divider, .diagram])
    #expect(doc.rows[2].embed?.source == old)
    #expect(doc.replacing(0...0, with: ["위"]) == raw)
    #expect(Block.parse(raw).filter { $0.kind == .embed }.map(\.source) == ["---", old])
  }
}
