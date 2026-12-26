<img src="clients/macos/Artwork/Inkblot.png" width="128" alt="Inkblot 앱 아이콘">

# Inkblot

**macOS 0.1.0과 Android 0.3.0부터 새 보관함을 사용합니다.** 이전 메모와 첨부는 이전되지 않습니다. 첫 실행에서 삭제를 확인하면 기기의 구버전 데이터가 영구 삭제됩니다. 필요한 자료는 업데이트 전에 별도로 백업하세요. 서버 주소와 인증 설정은 유지됩니다.

서식을 화면에서 직접 편집하는 로컬 메모 앱입니다. 메모를 게시하면 이 Mac에서 읽기 전용 미리보기로 열립니다. 웹에 공개되지 않습니다. 기본값은 로컬 저장이며 [개인 동기화 서버](server/README.md)를 설정하면 Mac과 Android 기기에서 같은 보관함을 사용할 수 있습니다.

## 공통 Core

macOS와 Android가 [Rust Core](core/README.md)를 앱 안에서 호출합니다. 각 기기에 독립된 SQLite DB를 두고 ProseMirror 호환 JSON으로 문서를 저장합니다. Rust가 편집 명령과 실행 취소를 처리하고 각 앱이 텍스트와 서식을 그립니다.

[동기화 서버](server/README.md)는 Rust와 Axum을 사용합니다. 세 플랫폼은 같은 Core의 문서 검증과 SQLite 저장, 증분 동기화 코드를 공유합니다.

## 목록에서 여러 메모 관리

- macOS에서는 ⌘ 클릭이나 ⇧ 클릭으로 선택하고 우클릭해 이동하거나 삭제합니다. 선택한 메모를 왼쪽 폴더로 끌어서 이동할 수도 있습니다. ⌘A로 현재 목록 전체를 선택하고 Delete로 삭제합니다.
- Android에서는 목록의 선택 버튼을 누르거나 메모를 길게 누릅니다. 여러 메모를 체크한 다음 아래에서 이동 또는 삭제를 선택합니다. 전체 선택은 검색으로 좁힌 목록에도 적용됩니다.
- 삭제한 메모는 최근 삭제된 항목에서 다른 폴더로 옮겨 복구할 수 있습니다. 이 목록에서 영구 삭제를 확인하면 동기화된 다른 기기에서도 삭제됩니다.

## Inkblot 설치와 자동 업데이트

[정식 릴리스](https://github.com/whitenight209/Inkblot/releases)에서 설치할 플랫폼을 선택하세요. macOS는 정상 종료 시 설치하고 Android는 OS 정책에 따라 설치 확인이 필요합니다.

## Android 클라이언트

Android 8.0 이상에서 메모를 작성하고 macOS와 같은 개인 서버에 동기화할 수 있습니다. [빌드, 설치 및 연결 방법](clients/android/README.md)을 참고하세요.

## macOS 클라이언트

[사용법과 기능](clients/macos/README.md) · [Known Issues](KNOWN_ISSUES.md) · [0.0.9 릴리스 노트](clients/macos/RELEASE-0.0.9.md) · [검증 기록](clients/macos/ACCEPTANCE.md)

macOS 14 이상과 Swift 5.9 이상을 지원하는 Xcode 도구가 필요합니다. 먼저 [공통 Core 빌드 환경](core/README.md)을 준비하세요. Apple Silicon에서 빌드와 실행을 확인했습니다.

저장소 루트에서 다음 명령을 실행합니다.

```sh
cd clients/macos
./build.sh
swift test --filter PublicationTests
./demo.sh
```

`demo.sh`는 임시 보관함을 만들어 실행합니다. 기본 앱 번들은 `clients/macos/dist/Inkblot.app`에 생성됩니다. 빌드 결과와 데모 데이터는 버전 관리에서 제외합니다.

## 앱 아이콘

`clients/macos`에서 `./Tools/make-icon.sh`를 실행하면 공유 벡터 원본 `Tools/DrawIcon.swift`에서 Android 런처 이미지, `Artwork/Inkblot.icns`와 문서용 PNG를 다시 만듭니다. 빌드에는 저장소의 ICNS를 직접 사용합니다.

```sh
swift Tools/CheckIcon.swift dist/Inkblot.app .build/Small-Icons.png
```

이 검사는 번들에서 아이콘을 읽어 해상도와 투명도를 확인하고 macOS가 반환한 앱 아이콘을 밝고 어두운 배경에 그립니다.

## 클라이언트 릴리즈

모든 정식 릴리즈에 macOS ZIP과 업데이트 서명, Android APK, 기존 사용자를 위한 동일한 파일 3개와 SHA256SUMS를 함께 첨부합니다. 두 플랫폼의 자동 업데이트를 위해 `v<macOS 버전>`과 `android-v<Android 버전>` 태그를 유지합니다. GitHub Latest는 macOS 태그로 지정합니다.

1. 두 앱의 버전과 빌드 번호를 올립니다. 변경 사항을 커밋하고 원격 저장소에 반영합니다.
2. 서명 키가 준비된 Mac에서 `./release-clients.sh`를 실행하면 빌드와 검증 결과가 `release/`에 생성됩니다. 로컬 실행은 GitHub에 파일을 보내지 않습니다.
3. 게시할 때는 저장소 루트에서 `./release-clients.sh --publish 릴리즈노트.md`를 실행합니다. 두 초안의 첨부 파일 목록과 SHA-256이 로컬 결과와 일치해야 공개됩니다. 검증 실패 시 GitHub 초안을 확인하세요.
