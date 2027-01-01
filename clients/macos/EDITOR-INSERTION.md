# 편집기별 블록 삽입과 서식 변경

Inkblot에서는 **빈 줄에서 새로 넣기**와 **선택한 글을 바꾸기**를 구분하는 편이 좋다. 예를 들어 표를 새로 만들 때는 위치가 중요하고, 문장을 제목으로 바꿀 때는 어느 문단이 바뀌는지 보이는 게 중요하다.

| 편집기 | 사용자가 하는 일 | Inkblot에 적용할 점 |
| --- | --- | --- |
| [Notion](https://www.notion.com/help/writing-and-editing-basics) | 블록 옆의 +를 누르거나 / 뒤에 블록 이름을 입력한다. /h1처럼 제목 단계를 지정하거나 기존 블록을 복제할 수도 있다. | 마우스와 키보드로 같은 항목을 찾게 한다. |
| [Apple 메모](https://support.apple.com/guide/notes/add-a-table-apd0a136b9cc/mac) | 도구 막대 또는 포맷 메뉴에서 표를 넣는다. 문단을 먼저 선택하면 선택한 글이 표로 바뀐다. | 선택한 텍스트가 있을 때는 메뉴에 ‘표로 변환’이라고 표시한다. |
| [Slack](https://slack.com/help/articles/202288908-Format-your-messages-in-Slack) | 서식 아이콘을 누르거나 텍스트를 선택해 효과를 고른다. [마크업 입력](https://slack.com/help/articles/360039953113-Format-your-messages-in-Slack-with-markup)도 선택할 수 있다. | 인라인 코드는 선택한 글자에, 코드 블록은 문단에 적용한다. |
| [Google Docs](https://support.google.com/docs/answer/11276813?hl=en) | @를 입력한 뒤 사람, 파일, 일정 등을 검색한다. [삽입 메뉴](https://support.google.com/docs/answer/15740443?hl=en)에서도 블록을 찾을 수 있다. | @는 다른 메모나 날짜처럼 참조할 대상을 검색할 때 유용하다. |
| [Obsidian](https://help.obsidian.md/plugins/command-palette) | 명령 팔레트에서 명령을 검색한다. [슬래시 명령 플러그인](https://help.obsidian.md/plugins/slash-commands)을 켜면 줄 시작이나 공백 뒤에서 /를 쓸 수 있다. | 블록과 문서 전체 명령을 구분하고 검색 결과에 단축키를 표시한다. |
| [WordPress](https://wordpress.org/documentation/article/adding-a-new-block/) | 상단이나 본문에서 +로 블록을 찾거나 /로 검색한다. 기존 블록 메뉴로 앞뒤에 추가할 수도 있다. | 새 블록이 들어갈 위치를 미리 보여준다. |

## Inkblot에 권하는 순서

1. **이번 수정본**에서는 드래그한 글 옆에서 제목과 본문, 글자 효과, 두 종류의 코드를 고른다. 표와 코드 블록은 상단 도구 막대에서도 넣을 수 있다.
2. **새 블록 삽입**은 빈 줄 왼쪽에 +를 보이고 /를 입력해도 같은 목록을 연다. 내용이 있는 문단은 그대로 두고 아래에 추가한다. ‘표’, ‘table’, ‘코드’, ‘code’를 모두 검색하고, 방향키와 Return으로 넣는다. Esc는 원래 입력을 그대로 남긴다.
3. **입력 단축 방식**으로 줄 시작에서 # 다음에 공백을 입력하면 제목으로, 백틱 세 개 다음에 Return을 누르면 코드 블록으로 바꾸는 방식을 고려한다. 코드 내부와 한글 조합 중에는 자동 변환을 끄고, 한 번의 실행 취소로 입력한 기호를 복원한다.
4. **참조 검색**은 @로 분리했다. 다른 메모를 제목으로 검색하고 ID로 이동한다. 자주 쓰는 표와 체크리스트는 상단에 계속 둔다.
