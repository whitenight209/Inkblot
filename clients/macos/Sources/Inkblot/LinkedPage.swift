import SwiftUI

struct PagePlan {
  weak var owner: RichView? = nil
  let original: String
  let project: (Embed) -> String?
}
enum PageFailure: LocalizedError {
  case title, stale
  var errorDescription: String? {
    switch self {
    case .title: "한 줄짜리 메모 제목을 입력하세요."
    case .stale: "원본 메모나 편집 상태가 변경되었습니다. 창을 닫고 다시 시도하세요."
    }
  }
}

extension Workspace {
  @MainActor func insertPage(_ name: String, request: EmbedRequest) throws {
    guard controller.embedRequest?.id == request.id, let id = selection, editable,
      let plan = request.plan, let owner = plan.owner, controller.view === owner,
      owner.window != nil
    else { throw PageFailure.stale }
    let link = try store.linkNewPage(parent: id, title: name, plan: plan)
    request.save(link)
  }
}
