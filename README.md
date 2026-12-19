<img src="clients/macos/Artwork/Inkblot.png" width="128" alt="Inkblot 앱 아이콘">

# Inkblot

Markdown을 입력하면서 같은 화면에서 서식을 확인하는 로컬 메모 앱입니다. 메모를 게시하면 이 Mac에서 읽기 전용 미리보기로 열립니다. 외부 공개나 서버 전송은 없습니다.

## macOS 클라이언트

[사용법과 기능](clients/macos/README.md) · [Known Issues](KNOWN_ISSUES.md) · [0.0.1 릴리스 노트](clients/macos/RELEASE-0.0.1.md) · [검증 기록](clients/macos/ACCEPTANCE.md)

macOS 14 이상과 Swift 5.9 이상을 지원하는 Xcode 도구가 필요합니다. Swift 패키지에 외부 의존성은 없습니다. Apple Silicon에서 빌드와 실행을 확인했습니다.

저장소 루트에서 다음 명령을 실행합니다.

```sh
cd clients/macos
./build.sh
swift test --filter PublicationTests
./demo.sh
```

`demo.sh`는 임시 보관함을 만들어 실행합니다. 기본 앱 번들은 `clients/macos/dist/Inkblot.app`에 생성됩니다. 빌드 결과와 데모 데이터는 버전 관리에서 제외합니다.

## 앱 아이콘

`clients/macos`에서 `./Tools/make-icon.sh`를 실행하면 Swift로 그린 벡터 원본을 바탕으로 `Artwork/Inkblot.icns`와 문서용 PNG를 다시 만듭니다. 빌드에는 저장소의 ICNS를 직접 사용합니다.

```sh
swift Tools/CheckIcon.swift dist/Inkblot.app .build/Small-Icons.png
```

이 검사는 번들에서 아이콘을 읽어 해상도와 투명도를 확인하고 macOS가 반환한 앱 아이콘을 밝고 어두운 배경에 그립니다.
