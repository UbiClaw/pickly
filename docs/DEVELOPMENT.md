# 개발 가이드

macOS 15 이상과 Swift 6 도구 체인이 필요합니다. 앱 내부 업데이트에는 `Package.resolved`에 고정한 Sparkle 패키지를 사용합니다. DMG를 만들 때는 `scripts/dmg-requirements.txt`에 고정한 Python 패키지를 `.build/dmg-tools` 가상환경에 설치합니다. 일반 개발 빌드는 현재 Mac용이고, Release 패키지는 Apple Silicon·Intel 공용입니다.

기본 빌드는 임시 코드 서명을 사용하므로 Xcode나 유료 개발자 가입 없이 빌드할 수 있습니다. 고정된 로컬 인증서를 사용하려면 `PICKLY_SIGN_IDENTITY='인증서 이름' ./scripts/build-app.sh`로 지정하거나, Git에서 제외된 `scripts/signing-identity.txt`에 인증서 이름 또는 지문을 저장하세요. 개인 키는 키체인에 보관하며 저장소나 앱에 포함하지 않습니다.

macOS의 사진 접근 허용은 앱의 코드 서명에 연결됩니다. 인증서나 앱 식별자를 바꾸면 사진 접근을 다시 허용해야 할 수 있습니다. 자체 서명은 Apple Developer ID 서명·공증과는 별개입니다.

```sh
cd pickly
./scripts/test.sh
./scripts/build-app.sh
open Pickly.app
```

`./scripts/test.sh`는 전체 Xcode 없이도 핵심 데이터 테스트를 실행합니다. 전체 Xcode의 XCTest 환경에서는 `swift test`도 사용할 수 있습니다. 개발용은 `swift run Pickly`, 테스트용 폴더는 `swift run Pickly --library /absolute/path`입니다. PhotoKit 접근은 개인정보 사용 설명이 포함된 `.app` 번들로 실행해야 합니다. `open Pickly.app --args --connect-photos`는 시작 시 사진 보관함 연결을 요청합니다.

`./scripts/package-release.sh`는 `release.json`의 버전·빌드로 검토용 universal DMG·ZIP을 만듭니다. 공식 배포는 [서명된 릴리스 절차](SIGNED_RELEASES.md)의 중앙 워크플로를 사용합니다. 태그를 push하는 것만으로 릴리스를 게시하지 않습니다.

미리보기에서도 **0~5**로 현재 사진·영상의 별점을 지정합니다. **0**은 별점 해제이며 상단에 현재 별점이 표시됩니다. 영상의 **↑/↓**는 음량을 5%씩 조절하고 다음 재생에도 기억합니다. **⌘+↑/↓**는 기존처럼 항목을 이동합니다.

영상 미리보기에서 영상 위로 마우스를 움직이거나 음량·건너뛰기·재생/일시정지 키를 누르면 기본 재생 컨트롤이 나타납니다. 마지막 움직임·입력 후 3초가 지나면 숨겨지며, 컨트롤 위에 마우스가 있거나 드래그 중이면 유지됩니다. 최초 기본 위치는 AVKit 기본값보다 24pt 아래이며, 사용자가 드래그한 위치는 미리보기 사이에도 유지됩니다.

## 저장소와 개인 데이터

소스·테스트·빌드 스크립트를 Git으로 관리합니다. 빌드 결과, 사진 분류 기록, 로컬 서명 설정은 Git에서 제외합니다. 사진 보관함 분류 기록은 `~/Library/Application Support/Gallery/Photos`에 저장하며, 이전 프로젝트 폴더의 `Photos` 기록은 첫 연결 시 자동으로 옮깁니다. 저장소를 옮겨도 원본 미디어 폴더와 그 안의 분류 기록은 유지됩니다.

기존 설치와의 호환성을 위해 Bundle ID, 설정 키, `.gallery` 분류 파일과 `Application Support/Gallery` 데이터 경로는 유지합니다. 앱 표시 이름과 배포 파일은 Pickly입니다.

## 업데이트 확인 구현

배포 앱은 `https://ubiclaw.pages.dev/app/pickly/updates/appcast.xml`을 읽고 Sparkle로 새 버전을 확인합니다. 고정된 Ed25519 공개키로 다운로드와 피드의 서명을 검증한 뒤 사용자가 선택하면 앱을 교체합니다. 사진·경로·계정 토큰·기기 식별자는 보내지 않습니다.

새 버전 자동 알림은 기본으로 켜져 있고 하루 간격으로 확인합니다. 자동 다운로드·설치는 별도 선택이며 기존 설정을 보존합니다. 앱이 종료되어 있으면 확인하지 않습니다. 수동 확인은 설정과 앱 메뉴에서 사용할 수 있습니다.

`PicklyDistributionBuild`와 공개키가 포함된 배포 `.app`에서만 실제 업데이트 설치를 연결합니다. `--library` 테스트 실행과 일반 개발·명령줄 실행은 설치를 수행하지 않으며, 독립 검사에는 주입한 릴리스 조회기를 사용합니다. 확인 실패를 최신 버전으로 표시하지 않습니다.

키 복원·고정과 DMG·ZIP 일치, 실제 일회용 앱 교체 검증은 [서명된 릴리스 절차](SIGNED_RELEASES.md)를 따릅니다. 앱의 Bundle ID와 데이터 경로는 유지합니다.

## 권한 안내

사진 보관함에는 PhotoKit 읽기·쓰기 권한을 사용합니다. 실제 사진 삭제 기능 때문에 읽기·쓰기 범위가 필요하며, 삭제 확인은 기존 흐름을 유지합니다. 폴더는 사용자가 선택한 위치를 연결합니다. 전체 디스크 접근·손쉬운 사용·화면 기록 권한은 추가하지 않습니다.

사진 권한은 앱 파일 드래그로 등록하는 방식이 아닙니다. 설정 옆의 작은 안내 창은 사진 접근 스위치와 앱 복귀를 안내합니다. 창 배치는 공개 창 메타데이터만 참고하며, 메타데이터가 없으면 화면 가장자리에 표시합니다. 권한은 사용자가 macOS에서 직접 허용합니다.

참고: [GitHub Releases API](https://docs.github.com/en/rest/releases/releases), [macOS 사진 접근 설정](https://support.apple.com/guide/mac-help/mchl244f2895/mac).
