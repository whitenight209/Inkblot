# Inkblot 기능과 라이브러리 검토

현재 macOS 앱과 Rust 코어·서버를 70개 기능 단위로 나누고, 구형 편집기와 실험 코드 16개를 따로 기록했습니다. **교체**는 이번 빌드에 적용한 항목입니다. **후보**는 비교 대상으로, 설치하거나 전환하지 않았습니다. 라이브러리 이름은 원문 자료로 연결됩니다.

## 코드 블록을 먼저 바꾼 이유

- **재현** — 코드 블록과 다음 문단 사이에서 Return을 누르면 첫 줄만 코드로 남았습니다. 화면의 줄 수는 늘어나더라도 두 번째 줄부터는 코드 복사와 구문 강조에서 빠졌습니다.
- **입력** — [Rustaco](https://github.com/object-pl/rustaco)의 Document와 [Ropey](https://docs.rs/ropey/1.6.1/ropey/struct.Rope.html)의 UTF-16 변환을 사용합니다. 실제 편집 구간을 받아 해당 코드 블록만 변경합니다. 전체 문자열로 들어오는 입력은 커서 뒤의 문자열부터 대조합니다. 문서 이력은 기존 TreeEditor가 관리합니다.
- **강조** — [Arborium](https://docs.rs/arborium/latest/arborium/)을 선택했습니다. Tree-sitter의 언어별 구문 범위를 TextKit 색상에 연결합니다. [Syntect](https://docs.rs/syntect/latest/syntect/)도 후보였지만 현재 선택한 20개 문법과 범위 반환 API를 먼저 검증한 Arborium을 채택했습니다. 두 엔진의 속도 비교는 하지 않았습니다.
- **비용** — 문법을 앱에 내장해 macOS 실행 파일이 약 11MB에서 50MB로 커졌습니다. 서버에서는 문법 의존성을 제외했습니다. 긴 블록은 비동기로 분석하지만 아직 블록 전체를 다시 파싱합니다.
- **다음 검토 순서** — 서버 토큰의 Keychain 이전, Markdown 변환의 기존 문서 호환성 비교, 선택 영역과 블록 경계에 대한 속성 검사입니다. 태그 상속, 잠금 범위, 게시 상태 등 앱의 결정이 필요한 규칙은 유지합니다.

## 검증 범위

- **앱**은 임시 보관함의 실제 AppKit 창으로 확인한 동작입니다. **화면**은 레이아웃과 캡처, **모델**은 관련 단위·저장 검사, **통합**은 로컬 클라이언트와 서버 또는 빌드 연결 검사, **소스**는 코드 경로 확인을 뜻합니다. 각 행의 검사 범위는 마지막 열에 한정됩니다.
- Rust 코어 14개, 서버 2개, Swift 21개 모음의 테스트 112개가 통과했습니다. 이 중 코드 블록 168개 조합은 매개변수 검사입니다. 별도 앱 검사에서 코드 관련 97개 확인 항목과 재시작 검사를 통과했습니다. 로컬 서버 통합 실행의 11개 테스트는 Swift 모음과 중복됩니다.
- macOS 앱은 `clients/macos`에서 `./regression.sh --current`로 검사합니다. 코어와 서버는 각각 `cargo test --lib`, `cargo test`를 사용하고, 임시 서버 왕복은 `server/integration.sh`를 사용했습니다. UI 검사는 45개 화면을 캡처했습니다.
- 운영 배포, 실제 사용자 데이터 변경, 외부 공유·재생, 물리 키보드와 입력기의 모든 조합, 다른 macOS 버전은 확인하지 않았습니다. 구형 편집기에만 있는 기능은 현재 앱의 기능으로 간주하지 않습니다.


## 문서 편집

| 번호 | 기능 | 구현 | 관련 라이브러리 | 판단 | 검증 | 적용 범위와 근거 |
|---:|---|---|---|---|---|---|
| 1 | 문서 트리와 블록 구조 | tree.rs · ProseMirror 호환 JSON | [yrs](https://docs.rs/yrs/latest/yrs/) · [comrak](https://docs.rs/comrak/latest/comrak/) | 유지 | 모델 | 편집 트리와 Markdown의 역할이 다르다. 기존 문서 형식과 ID를 보존한다. |
| 2 | 편집 이벤트 전달 | TreeTextView · UniFFI | [uniffi](https://docs.rs/uniffi/latest/uniffi/) · [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) | 유지 | 앱 | UTF-16 위치와 실제 치환 범위를 전달한다. 조합 입력 확정 뒤에는 커서 뒤의 텍스트를 먼저 보존한다. |
| 3 | 한글 조합·이모지·선택 치환 | TextKit · Rust UTF-16 | [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) · [Ropey](https://docs.rs/ropey/1.6.1/ropey/struct.Rope.html) · [unicode-segmentation](https://docs.rs/unicode-segmentation/latest/unicode_segmentation/) | 부분 적용 | 모델 | 코드 블록은 Ropey로 변환한다. 그 밖의 편집은 기존 경로를 유지한다. 실제 입력기 전종은 미검증이다. |
| 4 | 실행 취소·다시 실행 | tree.rs · 문서 변경 이력 | [rustaco-core](https://github.com/object-pl/rustaco) · [undo](https://docs.rs/undo/latest/undo/) | 유지 | 앱 | 코드와 일반 문단을 오가는 한 개의 실행 취소 이력을 유지한다. |
| 5 | 잘라내기·복사·붙여넣기·전체 선택 | NSTextView · NSPasteboard | [NSPasteboard](https://developer.apple.com/documentation/appkit/nspasteboard) · [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) | 유지 | 앱 | 시스템 편집 명령을 유지한다. 별도 보드로 여러 줄 붙여넣기를 검사했다. |
| 6 | 제목·머리말·부머리말·본문 전환 | tree.rs · heading, paragraph | [comrak](https://docs.rs/comrak/latest/comrak/) · [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) | 유지 | 모델 | 첫 줄은 제목으로 강제하지 않는다. 문단 형식은 문서 트리에서 관리한다. |
| 7 | 굵게·기울임·밑줄·취소선·강조 | tree.rs · marks | [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) · [comrak](https://docs.rs/comrak/latest/comrak/) | 유지 | 모델 | 문자 속성은 AppKit에서 그린다. Markdown 파서만으로 편집 이력까지 처리할 수 없다. |
| 8 | 인라인 코드 | tree.rs · code mark | [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) · [comrak](https://docs.rs/comrak/latest/comrak/) | 유지 | 모델 | 한 문장 안에서 쓰는 코드와 독립 블록을 구분한다. |
| 9 | 웹 링크·클릭 처리 | tree.rs · 링크 속성 | [url](https://docs.rs/url/latest/url/) · [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) | 유지 | 모델 | URL 해석과 메모 내부 라우팅을 분리한다. |
| 10 | 글머리·번호 목록·인용 | tree.rs · 블록 명령 | [pulldown-cmark](https://docs.rs/pulldown-cmark/latest/pulldown_cmark/) · [comrak](https://docs.rs/comrak/latest/comrak/) | 유지 | 모델 | 가져오기와 내보내기에 파서를 사용하고 편집은 트리가 맡는다. |
| 11 | 할 일 생성·체크·전체 해제 | tree.rs · taskList | [comrak](https://docs.rs/comrak/latest/comrak/) · [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) | 유지 | 앱 | 문서 끝과 기존 문장 아래의 삽입 위치 및 실행 취소를 검사했다. |
| 12 | 문단 추가·블록 위아래 이동·삭제 | TreeTextView.actions · tree.rs | [yrs](https://docs.rs/yrs/latest/yrs/) | 유지 | 모델 | 목록 이동 라이브러리만으로는 문서 경계 규칙을 대체할 수 없다. |
| 13 | 블록 삽입 위치 | tree.rs · component 명령 | [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) | 유지 | 앱 | 빈 일반 문단만 대체하고 내용이 있으면 아래에 추가한다. 앱의 동작 규칙이다. |
| 14 | 선택 서식 막대 | SelectionBar · AppKit | [NSVisualEffectView](https://developer.apple.com/documentation/appkit/nsvisualeffectview) · [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) | 유지 | 앱 | 드래그한 영역과 화면 경계 계산은 네이티브 레이아웃을 사용한다. |
| 15 | 빈 줄의 추가 버튼 | TreeTextView · tracking area | [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) · [NSVisualEffectView](https://developer.apple.com/documentation/appkit/nsvisualeffectview) | 유지 | 앱 | 빈 줄에서만 열리고 표와 코드 내부에서는 숨긴다. |
| 16 | 슬래시 메뉴·이름 검색·// 입력 | InsertionMenu · 별칭 사전 | [nucleo-matcher](https://docs.rs/nucleo-matcher/latest/nucleo_matcher/) · [NSVisualEffectView](https://developer.apple.com/documentation/appkit/nsvisualeffectview) | 후보 | 앱 | 명령이 늘어나면 퍼지 검색을 검토한다. 트리거와 취소 규칙은 앱에서 관리한다. |
| 17 | @ 메모 참조·내부 링크 이동 | UUID · inkblot 링크 | [uuid](https://docs.rs/uuid/latest/uuid/) · [url](https://docs.rs/url/latest/url/) · [nucleo-matcher](https://docs.rs/nucleo-matcher/latest/nucleo_matcher/) | 유지 | 앱 | 참조 ID, 잠금, 휴지통, 자기 참조를 앱에서 검사한다. |

## 코드 블록

| 번호 | 기능 | 구현 | 관련 라이브러리 | 판단 | 검증 | 적용 범위와 근거 |
|---:|---|---|---|---|---|---|
| 18 | 코드 입력·교체·삭제 | tree.rs · edit_code | [rustaco-core](https://github.com/object-pl/rustaco) · [Ropey](https://docs.rs/ropey/1.6.1/ropey/struct.Rope.html) | 교체 | 앱 | Rustaco Document가 해당 블록 안에서 선택 범위를 편집한다. 문서 전체의 구분선을 수정하지 않는다. |
| 19 | Return·빈 줄·연속 줄바꿈 | codeNewline · Rustaco | [rustaco-core](https://github.com/object-pl/rustaco) | 교체 | 앱 | 아래에 빈 줄·문장·할 일이 있어도 같은 코드 블록 안에서 줄을 추가한다. |
| 20 | 중괄호·괄호·대괄호·들여쓰기 | Rustaco · Document.newline | [rustaco-core](https://github.com/object-pl/rustaco) | 교체 | 앱 | Rustaco 기본 동작으로 현재 줄의 들여쓰기를 유지한다. 괄호나 콜론에 대한 앱 전용 규칙은 없다. |
| 21 | 여러 줄 붙여넣기·범위 치환 | codeReplace · Document.insert | [rustaco-core](https://github.com/object-pl/rustaco) · [Ropey](https://docs.rs/ropey/1.6.1/ropey/struct.Rope.html) | 교체 | 앱 | 한 번에 붙여넣은 텍스트의 기존 들여쓰기와 마지막 빈 줄을 보존한다. |
| 22 | 블록 이탈·선택 문단 묶기와 해제 | ⌘Return · toggleCodeBlock | [rustaco-core](https://github.com/object-pl/rustaco) · [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) | 유지 | 앱 | 코드 바깥의 일반 문단 생성과 변환은 문서 구조 명령이다. |
| 23 | 언어별 구문 강조 | syntax.rs · Tree-sitter | [arborium](https://docs.rs/arborium/latest/arborium/) · [syntect](https://docs.rs/syntect/latest/syntect/) | 교체 | 모델 | 20개 문법을 컴파일했다. Swift 정규식과 키워드 목록은 제거했다. 일반 텍스트는 색상을 적용하지 않는다. |
| 24 | 언어 선택·언어 저장·코드만 복사 | CodeHeader · NSPopUpButton | [arborium](https://docs.rs/arborium/latest/arborium/) · [NSPasteboard](https://developer.apple.com/documentation/appkit/nspasteboard) | 유지 | 앱 | 언어와 복사 범위를 검사했다. 실제 시스템 클립보드는 덮어쓰지 않았다. |
| 25 | 긴 코드 강조·입력 지연 | DocumentWork · Task | [arborium](https://docs.rs/arborium/latest/arborium/) · [rayon](https://docs.rs/rayon/latest/rayon/) | 부분 적용 | 앱 | 16,384 UTF-16 단위를 초과하는 블록은 비동기 분석한다. 오래된 결과는 버린다. 증분 파싱은 미적용이다. |

## 표

| 번호 | 기능 | 구현 | 관련 라이브러리 | 판단 | 검증 | 적용 범위와 근거 |
|---:|---|---|---|---|---|---|
| 26 | 기본 표 생성·셀 편집 | tree.rs · table · TextKit | [NSTableView](https://developer.apple.com/documentation/appkit/nstableview) · [comrak](https://docs.rs/comrak/latest/comrak/) | 유지 | 앱 | NSTableView는 독립 표에 적합하다. 본문과 연속 선택되는 현재 표는 문서 노드로 보존한다. |
| 27 | 행·열 경계의 + 버튼 | TreeTextView · EditorGrid | [NSTableView](https://developer.apple.com/documentation/appkit/nstableview) · [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) | 유지 | 화면 | 처음과 끝 경계까지 버튼 위치와 잘림을 확인했다. |
| 28 | 행·열 삽입·삭제·마지막 셀 보호 | tree.rs · edit_table | [tabled](https://docs.rs/tabled/latest/tabled/) · [NSTableView](https://developer.apple.com/documentation/appkit/nstableview) | 유지 | 앱 | tabled는 출력용이다. 셀 구조 변경과 마지막 행·열 보호를 담당하는 대체재로 채택하지 않았다. |
| 29 | 셀 간 Tab·Shift-Tab 이동 | TreeTextView · moveBetweenCells | [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) · [NSTableView](https://developer.apple.com/documentation/appkit/nstableview) | 유지 | 모델 | 셀 이동을 일반 텍스트의 탭 입력과 구분한다. |

## 메모·폴더

| 번호 | 기능 | 구현 | 관련 라이브러리 | 판단 | 검증 | 적용 범위와 근거 |
|---:|---|---|---|---|---|---|
| 30 | 메모 생성·복제·고정 | model.rs · Workspace | [uuid](https://docs.rs/uuid/latest/uuid/) · [serde_json](https://docs.rs/serde_json/latest/serde_json/) | 유지 | 앱 | 복제할 때 문서와 개별 태그를 유지한다. |
| 31 | 이동·다중 선택·드래그 | edit_selection · NotesTable | [NSTableView](https://developer.apple.com/documentation/appkit/nstableview) · [NSOutlineView](https://developer.apple.com/documentation/appkit/nsoutlineview) | 유지 | 모델 | 선택 목록과 이동 대상의 접근 가능 여부를 확인한다. |
| 32 | 휴지통·복구·영구 삭제 | model.rs · NoteCommand | [rusqlite](https://docs.rs/rusqlite/latest/rusqlite/) | 유지 | 모델 | 영구 삭제는 실제 보관함에 실행하지 않았다. 임시 데이터로 상태 변경을 검사했다. |
| 33 | 초안·게시·편집 전환 | Publication · Store.transition | [rusqlite](https://docs.rs/rusqlite/latest/rusqlite/) | 유지 | 모델 | 게시 상태는 앱 내 읽기 전용이다. 웹 공개 또는 계정 권한 기능과 구분한다. |
| 34 | 폴더 생성·이름 변경·삭제 | Organization · Detail | [NSOutlineView](https://developer.apple.com/documentation/appkit/nsoutlineview) · [uuid](https://docs.rs/uuid/latest/uuid/) | 유지 | 모델 | 이름·기본 폴더·삭제 시 메모 귀속 정책을 유지한다. |
| 35 | 하위 폴더·재배치·순환 방지 | Organization · ancestors | [petgraph](https://docs.rs/petgraph/latest/petgraph/) · [NSOutlineView](https://developer.apple.com/documentation/appkit/nsoutlineview) | 후보 | 모델 | 현재 단일 부모 구조는 단순 순회로 충분하다. 다중 부모나 링크 그래프에 petgraph를 검토한다. |
| 36 | 사이드바 펼침·정렬·메모 수 | NSOutlineView · SidebarCell | [NSOutlineView](https://developer.apple.com/documentation/appkit/nsoutlineview) | 유지 | 화면 | 잠긴 폴더의 직접 소속 메모 수, 아이콘·화살표·숫자 정렬을 검사했다. |
| 37 | 목록·갤러리·제목순·시간 그룹 | NoteListIndex · GalleryView | [NSCollectionView](https://developer.apple.com/documentation/appkit/nscollectionview) · [NSTableView](https://developer.apple.com/documentation/appkit/nstableview) | 유지 | 앱 | 목록과 갤러리 전환, 그룹과 정렬 결과를 비교했다. |

## 태그·검색

| 번호 | 기능 | 구현 | 관련 라이브러리 | 판단 | 검증 | 적용 범위와 근거 |
|---:|---|---|---|---|---|---|
| 38 | 기본 태그·상위 폴더 상속 | tags.rs · create_tagged_note | [serde_json](https://docs.rs/serde_json/latest/serde_json/) | 유지 | 앱 | 생성 시 한 번만 합친다. 이후 폴더를 옮겨도 자동으로 재적용하지 않는다. |
| 39 | 메모 태그 추가·삭제·수정 | Tags · NSTokenField | [NSTokenField](https://developer.apple.com/documentation/appkit/nstokenfield) | 유지 | 앱 | macOS 토큰 입력과 Rust의 중복 제거를 사용한다. |
| 40 | 본문 #태그·자동완성 | Library · InsertionMenu | [NSTokenField](https://developer.apple.com/documentation/appkit/nstokenfield) · [nucleo-matcher](https://docs.rs/nucleo-matcher/latest/nucleo_matcher/) | 후보 | 앱 | 태그 수가 많아지면 후보 순위만 바꿀 수 있다. 잠긴 폴더는 후보에서 제거한다. |
| 41 | 태그 다중 선택·모두 또는 하나 이상 | Scope · NoteListIndex | [SQLite FTS5](https://sqlite.org/fts5.html) | 유지 | 앱 | 현재는 캐시한 집합 연산을 사용한다. 대용량에서는 SQL 교집합과 비교할 수 있다. |
| 42 | 스마트 폴더·조건 저장 | Smart · Criterion | [rusqlite](https://docs.rs/rusqlite/latest/rusqlite/) | 유지 | 모델 | 고정, 첨부, 미완료, 완료, 표, 태그, 스케치, 오늘, 최근 7일·30일 조건이 있다. |
| 43 | 전체 메모·첨부 이름·OCR 검색 | SQLite FTS5 · SearchRequest | [SQLite FTS5](https://sqlite.org/fts5.html) · [tantivy](https://docs.rs/tantivy/latest/tantivy/) | 유지 | 앱 | FTS 결과를 보완하는 문자열 검색이 있다. 별도 색인 도입은 실제 검색 병목을 측정한 뒤 결정한다. |
| 44 | 현재 메모에서 찾기 | NSTextFinder · ⌘F | [NSTextFinder](https://developer.apple.com/documentation/appkit/nstextfinder) | 유지 | 소스 | 시스템 찾기 명령 연결을 확인했다. 모든 키보드 조합을 시험하지 않았다. |

## 잠금·보안

| 번호 | 기능 | 구현 | 관련 라이브러리 | 판단 | 검증 | 적용 범위와 근거 |
|---:|---|---|---|---|---|---|
| 45 | 폴더 공용 비밀번호 설정·변경·해제 | FolderLocks · CommonCrypto | [argon2](https://docs.rs/argon2/latest/argon2/) · [Keychain](https://developer.apple.com/documentation/security/keychain-services) | 후보 | 앱 | 현재 검증 방식은 유지했다. 향후 변경 시 기존 비밀번호 검증 정보의 이전 설계가 필요하다. |
| 46 | 폴더 진입·자동 재잠금 | FolderLocks · Workspace | [NSOutlineView](https://developer.apple.com/documentation/appkit/nsoutlineview) | 유지 | 앱 | Space 전환 시 선택을 유지한다. 폴더 이탈, 화면 잠금, 잠자기, 사용자 전환 시 다시 잠근다. 잠금은 이 Mac의 표시 정책이다. |
| 47 | 잠금 시 검색·참조·태그·하위 폴더 숨김 | visibleLibrary · 잠금된 하위 트리 필터 | [rusqlite](https://docs.rs/rusqlite/latest/rusqlite/) | 유지 | 앱 | 노출 가능한 항목을 먼저 걸러야 한다. SQLite 자체가 이 표시 규칙을 결정하지 않는다. |
| 48 | 서버 토큰 보관 | Settings · Sync.json 파일 권한 0600 | [Keychain](https://developer.apple.com/documentation/security/keychain-services) | 후보 | 소스 | 토큰을 Keychain으로 옮기는 것을 권장한다. 이번 작업에서 사용자 자격 증명은 변경하지 않았다. |

## 파일·미디어·공유

| 번호 | 기능 | 구현 | 관련 라이브러리 | 판단 | 검증 | 적용 범위와 근거 |
|---:|---|---|---|---|---|---|
| 49 | 첨부 추가·삭제·저장 | NSOpenPanel · Attachment | [NSOpenPanel](https://developer.apple.com/documentation/appkit/nsopenpanel) · [Quick Look](https://developer.apple.com/documentation/quicklookui) | 유지 | 모델 | 현재 파일당 제한은 10MB다. 임시 파일 저장과 복구를 검사했다. Finder 직접 선택은 제외했다. |
| 50 | 이미지 첨부 보기 | Media · AppKit · ImageIO | [Quick Look](https://developer.apple.com/documentation/quicklookui) | 후보 | 모델 | 다양한 파일 미리보기에는 Quick Look을 검토한다. 현재 이미지 디코딩과 오류 처리를 검사했다. |
| 51 | 손글씨·스케치·PNG | Paper · Core Graphics | [NSBezierPath](https://developer.apple.com/documentation/appkit/nsbezierpath) | 유지 | 화면 | 필획 저장, 이미지 생성과 시트 표시를 확인했다. 실제 태블릿 필압은 미검증이다. |
| 52 | 이미지 글자 인식·검색 | Vision · recognized | [Vision](https://developer.apple.com/documentation/vision/vnrecognizetextrequest) | 유지 | 모델 | 테스트 이미지와 손상된 이미지에 대한 처리를 검사했다. |
| 53 | 시스템 공유 | NSSharingServicePicker | [NSSharingServicePicker](https://developer.apple.com/documentation/appkit/nssharingservicepicker) | 유지 | 소스 | 현재 공유 내용은 본문 텍스트다. 외부 수신자에게 전송하지 않았다. |

## 문서 변환

| 번호 | 기능 | 구현 | 관련 라이브러리 | 판단 | 검증 | 적용 범위와 근거 |
|---:|---|---|---|---|---|---|
| 54 | Markdown 가져오기·내보내기 | document.rs · 자체 트리 변환 | [comrak](https://docs.rs/comrak/latest/comrak/) · [pulldown-cmark](https://docs.rs/pulldown-cmark/latest/pulldown_cmark/) | 후보 | 모델 | 파서와 편집 모델을 바로 통합하면 전용 블록이 손실될 수 있다. 먼저 기존 왕복 테스트로 차이를 수집한다. |
| 55 | HTML 가져오기·내보내기 | htmd · ammonia · pulldown-cmark | [htmd](https://docs.rs/htmd/latest/htmd/) · [ammonia](https://docs.rs/ammonia/latest/ammonia/) · [pulldown-cmark](https://docs.rs/pulldown-cmark/latest/pulldown_cmark/) | 유지 | 모델 | 이미 Rust 변환기와 정리 라이브러리를 사용한다. 기존 문서와 변환 사례를 검사했다. |
| 56 | 호환 Markdown·첨부 묶음 내보내기 | PortableMarkdown | [comrak](https://docs.rs/comrak/latest/comrak/) · [zip](https://docs.rs/zip/latest/zip/) | 유지 | 모델 | 전용 블록의 호환 변환, 임시 디렉터리와 오류 시 정리를 검사했다. ZIP 배포는 별도 기능이다. |

## 저장·동기화·서버

| 번호 | 기능 | 구현 | 관련 라이브러리 | 판단 | 검증 | 적용 범위와 근거 |
|---:|---|---|---|---|---|---|
| 57 | 자동 저장·수동 저장·재시작 | store.rs · SQLite · Store | [rusqlite](https://docs.rs/rusqlite/latest/rusqlite/) | 유지 | 앱 | 문서·태그·첨부를 저장하고 임시 보관함을 새 프로세스로 열어 비교했다. |
| 58 | 변경 기록·첨부 분리·검색 인덱스 | SQLite · SHA-256 · FTS5 | [sha2](https://docs.rs/sha2/latest/sha2/) · [SQLite FTS5](https://sqlite.org/fts5.html) · [rusqlite](https://docs.rs/rusqlite/latest/rusqlite/) | 유지 | 모델 | 변경한 메모만 다시 색인한다. 외부 파일과 메타데이터 보존을 검사했다. |
| 59 | 보관함 검증·손상 처리 | lib.rs · Codable · serde_json | [serde_json](https://docs.rs/serde_json/latest/serde_json/) | 유지 | 모델 | 폴더 사이클, 중복 ID, 잘못된 트리를 거부한다. 예전 보관함 자동 이전은 지원하지 않는다. |
| 60 | 연결 테스트·수동 및 자동 동기화 | Settings · SyncClient · transport.rs | [ureq](https://docs.rs/ureq/latest/ureq/) · [url](https://docs.rs/url/latest/url/) | 유지 | 통합 | 임시 토큰으로 로컬 서버에 연결했다. 운영 서버에는 쓰지 않았다. |
| 61 | 전체 전송·변경분 전송·ETag | sync.rs · manifest · HTTP 조건 | [sha2](https://docs.rs/sha2/latest/sha2/) · [ureq](https://docs.rs/ureq/latest/ureq/) | 유지 | 통합 | 로컬 통합 검사에서 다시 내려받은 보관함을 비교했다. |
| 62 | 병합·충돌 처리 | merge_library · 기준 버전과 사본 비교 | [similar](https://docs.rs/similar/latest/similar/) · [automerge](https://docs.rs/automerge/latest/automerge/) · [yrs](https://docs.rs/yrs/latest/yrs/) | 후보 | 모델 | 충돌 사본을 비교하려면 similar가 적합하다. 실시간 공동 편집용 CRDT는 데이터 형식과 프로토콜 변경이 필요하다. |
| 63 | 파일·동영상 전송 | Sync · transport · 서버 미디어 경로 | [ureq](https://docs.rs/ureq/latest/ureq/) · [axum](https://docs.rs/axum/latest/axum/) | 유지 | 통합 | 로컬 두 클라이언트의 파일 업로드와 내려받기를 검사했다. |
| 64 | API 토큰·단일 보관함 서버 | Axum · Tokio · 공용 토큰 | [axum](https://docs.rs/axum/latest/axum/) | 유지 | 통합 | 유효·잘못된 토큰과 미디어 요청을 검사했다. 사용자별 계정과 역할은 제공하지 않는다. |

## 앱 셸·배포

| 번호 | 기능 | 구현 | 관련 라이브러리 | 판단 | 검증 | 적용 범위와 근거 |
|---:|---|---|---|---|---|---|
| 65 | 설정·동기화 상태 | SwiftUI · AppKit | [NSToolbar](https://developer.apple.com/documentation/appkit/nstoolbar) | 유지 | 화면 | 설정 화면과 임시 설정 파일을 검사했다. 실제 사용자의 연결 정보는 건드리지 않았다. |
| 66 | 도구 막대·사이드바·전체 화면·메뉴 | NSToolbar · NSWindow | [NSToolbar](https://developer.apple.com/documentation/appkit/nstoolbar) · [NSOutlineView](https://developer.apple.com/documentation/appkit/nsoutlineview) | 유지 | 화면 | 메뉴 활성 상태와 도구 막대 배치를 검사했다. 모든 시스템 메뉴 항목의 실조작은 제외했다. |
| 67 | 스크롤 막대·글자 크기·라이트·다크 | NSScroller.small · 시스템 색상 | [NSScroller](https://developer.apple.com/documentation/appkit/nsscroller) · [NSColor](https://developer.apple.com/documentation/appkit/nscolor) | 유지 | 화면 | 850·1160·1440pt 창 크기와 두 모드에서 화면을 확인했다. |
| 68 | 버전 확인·서명·자동 설치 | Updates · GitHub Releases · CryptoKit | [Sparkle](https://sparkle-project.org/documentation/) · [CryptoKit](https://developer.apple.com/documentation/cryptokit) | 후보 | 모델 | 업데이트 피드와 서명 체계가 다르다. 기존 검증을 유지하고 임시 앱 교체를 검사했다. 실제 배포는 제외했다. |
| 69 | Swift와 Rust 연결 | UniFFI · 정적 링크 | [uniffi](https://docs.rs/uniffi/latest/uniffi/) | 유지 | 통합 | 새 강조 API의 바인딩을 재생성했다. 서버 빌드에서는 편집용 구문 문법을 제외했다. |
| 70 | 자동 검사·화면 캡처 | Swift Testing · Rust test · ScreenCaptureKit | [Swift Testing](https://developer.apple.com/documentation/testing) · [proptest](https://docs.rs/proptest/latest/proptest/) · [SnapshotTesting](https://github.com/pointfreeco/swift-snapshot-testing) · [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit) | 후보 | 앱 | 코드 블록과 표의 경계에는 속성 검사를 추가하고 화면 비교에는 스냅샷 도구를 검토한다. |

## 구형 편집기·실험 코드

| 번호 | 기능 | 구현 | 관련 라이브러리 | 판단 | 검증 | 적용 범위와 근거 |
|---:|---|---|---|---|---|---|
| 71 | 원문·나란히·미리보기 모드 | Mode · RichView · Preview | [NSTextView](https://developer.apple.com/documentation/appkit/nstextview) | 별도 | 소스 | 현재 NoteDetail은 TreeTextView를 사용한다. 구형 모드별 화면을 현재 기능으로 집계하지 않았다. |
| 72 | 입력 중 Markdown 자동 변환·/turn | RichDocument · RichEditor | [comrak](https://docs.rs/comrak/latest/comrak/) · [pulldown-cmark](https://docs.rs/pulldown-cmark/latest/pulldown_cmark/) | 별도 | 모델 | 구형 파서 테스트는 존재한다. 현재 슬래시 메뉴와 동작이 다르다. |
| 73 | 복합 표·셀 병합·너비 조절 | ComplexGrid · GridCanvas | [NSTableView](https://developer.apple.com/documentation/appkit/nstableview) · [tabled](https://docs.rs/tabled/latest/tabled/) | 별도 | 모델 | 기본 표와 구분한다. 병합 규칙은 출력 라이브러리만으로 대체할 수 없다. |
| 74 | 웹 링크 카드·미리보기 | Embed · Cards | [Link Presentation](https://developer.apple.com/documentation/linkpresentation) · [url](https://docs.rs/url/latest/url/) | 별도 | 소스 | 본문 링크와 구형 카드를 구분한다. 링크 메타데이터는 네트워크 요청이 수반될 수 있다. |
| 75 | YouTube 삽입 | Embed · WebKit | [WebKit](https://developer.apple.com/documentation/webkit/wkwebview) | 별도 | 소스 | 실제 원격 재생은 검사하지 않았다. |
| 76 | 로컬 동영상 카드 | ClipStore · AVKit | [AVKit](https://developer.apple.com/documentation/avkit/avplayerview) | 별도 | 소스 | 미디어 동기화와 달리 구형 카드에서의 재생은 이번 검사에 포함하지 않았다. |
| 77 | 구형 코드 편집 시트 | ExtraViews · SyntaxColor | [rustaco-core](https://github.com/object-pl/rustaco) · [arborium](https://docs.rs/arborium/latest/arborium/) | 별도 | 소스 | 공유 색상 처리는 바뀌었다. 현재 본문의 코드 블록과 별도 구현이다. |
| 78 | 강조 상자·접기·구분선 | ExtraBlocks · Cards | [NSVisualEffectView](https://developer.apple.com/documentation/appkit/nsvisualeffectview) · [NSOutlineView](https://developer.apple.com/documentation/appkit/nsoutlineview) | 별도 | 소스 | 표시 요소는 AppKit으로 가능하다. 문서 노드와 접힘 상태 규칙이 필요하다. |
| 79 | 본문 내 이미지·파일 카드 | Embed · Cards | [Quick Look](https://developer.apple.com/documentation/quicklookui) · [NSOpenPanel](https://developer.apple.com/documentation/appkit/nsopenpanel) | 별도 | 소스 | 현재 제공하는 메모 첨부와 다른 삽입 경로다. |
| 80 | 목차·제목 이동 | OutlineEntry · Preview | [comrak](https://docs.rs/comrak/latest/comrak/) · [NSOutlineView](https://developer.apple.com/documentation/appkit/nsoutlineview) | 별도 | 소스 | 제목 정보는 편집 트리에서 얻을 수 있다. 기본 편집기에는 목차 메뉴가 없다. |
| 81 | 수식 조판 | FormulaParser | [pulldown-latex](https://docs.rs/pulldown-latex/latest/pulldown_latex/) · [typst](https://docs.rs/typst/latest/typst/) | 별도 | 모델 | 수식 문법 파싱과 네이티브 조판은 분리해야 한다. 현재 처리하는 일부 문법만 검사했다. |
| 82 | 흐름도 | FlowLayout · FlowDiagram | [petgraph](https://docs.rs/petgraph/latest/petgraph/) · [layout-rs](https://docs.rs/layout-rs/latest/layout/) | 별도 | 모델 | 노드 순회와 화면 배치를 구분한다. 순환·합류 검사 예제가 있다. |
| 83 | 날짜·상태·결정 카드 | ExtraBlocks · Embed | [NSDatePicker](https://developer.apple.com/documentation/appkit/nsdatepicker) · [chrono](https://docs.rs/chrono/latest/chrono/) | 별도 | 소스 | 날짜 선택은 시스템 UI를 쓸 수 있다. 상태와 결정 내용은 앱 전용 데이터다. |
| 84 | 하위 페이지 생성·페이지 링크 | LinkedPage · PagePlan | [uuid](https://docs.rs/uuid/latest/uuid/) · [rusqlite](https://docs.rs/rusqlite/latest/rusqlite/) | 별도 | 모델 | 새 메모와 부모 링크의 원자적 저장은 검사했다. 현재 @ 링크 메뉴와 구분한다. |
| 85 | 오프라인 CloudKit 실험 | Offline.swift · DEBUG | [CloudKit](https://developer.apple.com/documentation/cloudkit) | 별도 | 모델 | 로컬 레코드 변환만 검사했다. 실제 iCloud에 연결하지 않았다. |
| 86 | 오프라인 오디오 실험 | Offline.swift · DEBUG | [AVFAudio](https://developer.apple.com/documentation/avfaudio/avaudiopcmbuffer) | 별도 | 모델 | 메모리 내 오디오 버퍼 변환을 검사했다. 마이크 녹음은 실행하지 않았다. |
