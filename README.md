<img src="clients/macos/Artwork/Thoth.png" width="128" alt="Thoth 앱 아이콘">

# Thoth

기존 Inkblot 앱의 새 이름입니다. 앱 식별자와 보관함 경로, 동기화 서버는 유지합니다.

Markdown을 입력하면서 같은 화면에서 서식을 확인하는 로컬 메모 앱입니다. 메모를 게시하면 이 Mac에서 읽기 전용 미리보기로 열립니다. 웹에 공개되지 않습니다. 기본값은 로컬 저장이며 [개인 동기화 서버](server/README.md)를 설정하면 여러 Mac에서 같은 보관함을 사용할 수 있습니다.

## Thoth 설치와 자동 업데이트

[macOS 0.0.11 다운로드](https://github.com/whitenight209/Inkblot/releases/tag/v0.0.11) · [Android 0.2.2 다운로드](https://github.com/whitenight209/Inkblot/releases/tag/android-v0.2.2)

기존 Inkblot 사용자는 두 플랫폼 모두 이번 버전을 직접 설치하세요. 이후 자동 업데이트는 각 앱에서 관리합니다. macOS는 정상 종료 시 설치하고 Android는 OS 정책에 따라 설치 확인이 필요합니다.

## Android 클라이언트

Android 8.0 이상에서 Markdown 메모를 작성하고 macOS와 같은 개인 서버에 동기화할 수 있습니다. [빌드, 설치 및 연결 방법](clients/android/README.md)을 참고하세요.

## macOS 클라이언트

[사용법과 기능](clients/macos/README.md) · [Known Issues](KNOWN_ISSUES.md) · [0.0.9 릴리스 노트](clients/macos/RELEASE-0.0.9.md) · [검증 기록](clients/macos/ACCEPTANCE.md)

macOS 14 이상과 Swift 5.9 이상을 지원하는 Xcode 도구가 필요합니다. Swift 패키지에 외부 의존성은 없습니다. Apple Silicon에서 빌드와 실행을 확인했습니다.

저장소 루트에서 다음 명령을 실행합니다.

```sh
cd clients/macos
./build.sh
swift test --filter PublicationTests
./demo.sh
```

`demo.sh`는 임시 보관함을 만들어 실행합니다. 기본 앱 번들은 `clients/macos/dist/Thoth.app`에 생성됩니다. 빌드 결과와 데모 데이터는 버전 관리에서 제외합니다.

## 앱 아이콘

`clients/macos`에서 `./Tools/make-icon.sh`를 실행하면 공유 원본 `clients/Artwork/Thoth.png`에서 Android 런처 이미지, `Artwork/Thoth.icns`와 문서용 PNG를 다시 만듭니다. 빌드에는 저장소의 ICNS를 직접 사용합니다.

```sh
swift Tools/CheckIcon.swift dist/Thoth.app .build/Small-Icons.png
```

이 검사는 번들에서 아이콘을 읽어 해상도와 투명도를 확인하고 macOS가 반환한 앱 아이콘을 밝고 어두운 배경에 그립니다.
