<p align="center">
  <img src="assets/title.png" alt="AI Usage" width="100%">
</p>

<p align="center">
  <b>English</b> · <a href="#korean">한국어</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/platform-macOS%2014+-0a84ff?style=flat-square&logo=apple&logoColor=white" alt="platform">
  <img src="https://img.shields.io/badge/Swift-6.0-f05138?style=flat-square&logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/desktop%20widget-WidgetKit-b36bff?style=flat-square" alt="desktop widget">
  <img src="https://img.shields.io/badge/Claude%20Code%20%2B%20Codex-multi--account-ffb547?style=flat-square" alt="Claude Code + Codex">
  <a href="https://github.com/TypoStudio/ai-usage/releases/latest"><img src="https://img.shields.io/github/v/release/TypoStudio/ai-usage?style=flat-square&logo=apple&logoColor=white&label=download&color=7c8cf8" alt="download"></a>
</p>

# AI Usage

A macOS **desktop widget** that shows the usage limits of several **Claude Code** and **Codex** accounts as activity rings. Glance at your desktop and see which account still has room, without opening a terminal.

<p align="center">
  <img src="assets/widgets.png" alt="Claude Code and Codex widgets" width="100%">
</p>

## Features

- 💍 **One gauge per account, three rings per gauge** — outer = 5-hour limit, middle = weekly limit, inner = weekly Fable limit. Codex has 5-hour and 7-day rings.
- 🧩 **Separate Claude Code and Codex widgets** — small (one account), medium (three accounts), and large (three accounts with numbers).
- 🧮 **All accounts in one widget** — the **All Accounts Usage** widget shows every Claude Code, Codex, and Antigravity account together (up to four).
- ⏱️ **Pace and run-out estimate** — each ring and bar has three layers: background, where usage should be by now to last exactly until the reset (mid tone), and actual usage. When you are ahead of pace, the on-pace part is shaded darker. The detail window shows current usage, on-pace usage, time left, and projected usage at reset, based on your average rate in the current window (over 100% means it runs out early; hover any value for an explanation, or click ⓘ for a larger panel with an hourly usage and token graph and the run-out time), and the large widget shows a 🔥 countdown when that comes before the reset.
- 🔴 **Alert colors** — a ring turns red past your threshold (default 90%). A dashed gray gauge means the token expired or the request failed.
- 🔎 **Auto-discovery** — finds the default `~/.claude` and `~/.codex` plus `~/.claude-*` and `~/.codex-*` config directories. Turn accounts on or off, reorder, or delete them in Settings.
- 🗂️ **Authentication environments** — create separate Claude Code or Codex account folders in Settings, with shared preferences, a change preview, and a backup before setup. New environments appear in the account list before login.
- 🪐 **Antigravity** — shows the limits reported by `agy usage --json`. To restore a removed account, open **Settings → Accounts → Add Path…** and choose `~/.gemini` or `~/.gemini/antigravity-cli`.
- 🔑 **Automatic token refresh** — sign in once per Claude account inside the app; it then keeps its own OAuth session alive (the way CLIProxyAPI does) and never touches Claude Code's credentials. Codex tokens are refreshed the same way the Codex CLI does.
- 🔔 **Notifications** — once when a limit crosses the threshold, when Codex workspace credits run out, and when a token refresh fails.
- 🪟 **Detail window** — every account with each limit, its percentage, time left, and the exact reset date and time.
- ⬆️ **Automatic updates** — checks GitHub releases on launch and installs new versions in place.
- 🌐 **Localized** — Korean, English, Japanese.

<p align="center">
  <img src="assets/app.png" alt="Detail window" width="70%">
</p>

## Install

### Homebrew

```bash
brew install --cask typostudio/tap/ai-usage
```

The app is not notarized, so if Gatekeeper blocks the first launch, clear the quarantine attribute once.

```bash
xattr -dr com.apple.quarantine /Applications/AIUsage.app
```

### Download

Grab `AIUsage-x.y.z.dmg` from the [**latest release**](https://github.com/TypoStudio/ai-usage/releases/latest), open it, and drag `AIUsage.app` into **Applications**. On first launch, right-click → **Open**.

### Add the widgets

1. Launch **AI Usage** once. It finds your accounts and starts refreshing every 2 minutes.
2. Right-click the desktop → **Edit Widgets…** → search for **AI Usage**.
3. Add the **Claude Code Usage** and **Codex Usage** widgets in the size you like.

Keep the app running. It launches at login by default. The widget only shows what the app writes, so if the app quits, the widget shows **Open the app**.

### CLI and MCP (no app needed)

The app bundles an `aiusage` command that fetches the same numbers with the same logic, so scripts and agents can read usage without the app running. `INSTALL=1 scripts/build-app.sh` links it to `~/.local/bin/aiusage`; otherwise call `/Applications/AIUsage.app/Contents/Helpers/aiusage`.

```
aiusage            # every enabled account as JSON (same shape as snapshot.json)
aiusage claude     # one provider only (claude | codex | antigravity)
aiusage mcp        # MCP server over stdio, one tool: get_usage { provider? }
```

MCP config, e.g. for Claude Code (`claude mcp add aiusage -- aiusage mcp`) or any client:

```json
{ "mcpServers": { "aiusage": { "command": "/Applications/AIUsage.app/Contents/Helpers/aiusage", "args": ["mcp"] } } }
```

Token refresh is shared with the app through a file lock, so running both at once is safe.

## Set up separate accounts

Open **Settings → Accounts → Authentication Setup…**, choose Claude Code or Codex, and enter your account names. Review the preview, then create the environments. Close CLI sessions before applying changes; the app waits for its own usage refresh to finish before setup.

Setup shares only the supported settings and resource folders. Credentials and account sessions stay separate. Existing conflicting files stop setup so you can resolve them without losing data. The result shows the backup location and commands to sign in to each account. Moving a Claude configuration directory can require signing in again because its Keychain entry depends on the directory path.

Backups skip runtime sockets and named pipes, and record those omissions in `backup-manifest.txt`. Credentials, settings, session files, and symbolic links are still backed up; a failure to copy those files stops setup.

Shell helpers are loaded in new zsh sessions; MCP sync and account email display require `jq`. Claude MCP configuration uses the shared `mcp.json` as its source; switching or syncing replaces each account's MCP list with that file. If Codex later replaces the shared `config.toml` link with a regular file, review the conflict before running setup again.

## How it works

- The app reads each account's credentials locally and calls the same usage endpoints the CLIs use: `api.anthropic.com/api/oauth/usage` for Claude Code, `chatgpt.com/backend-api/wham/usage` for Codex.
- Claude credentials are read from the Keychain through `/usr/bin/security`, the same way Claude Code stores them, so no extra Keychain prompt appears.
- Results go to a snapshot file in an App Group container. The sandboxed widget only reads that file. **Tokens are never written to the snapshot and never leave your Mac.**
- Hourly token counts come from the session logs Claude Code and Codex keep on your Mac. Only token numbers are read, never conversation text, and the usage history stays on your Mac.
- Codex ring positions are chosen by window length, not by field order, because plans differ (a Team plan reports the 7-day window as primary).

## Build from source

Requires macOS 14+, Xcode 16+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
Widget extensions only load when signed by a team, so you need an Apple Development certificate. A free Apple ID works. Ad-hoc signing is not enough.

```bash
INSTALL=1 ./scripts/build-app.sh      # test, build, make a dmg, install to /Applications, launch
```

For development: `AIUSAGE_TEAM=<team id> xcodegen generate && open AIUsage.xcodeproj`.
Core logic tests: `cd Packages/AIUsageCore && swift test`.

## Requirements

- macOS 14 (Sonoma) or later
- Claude Code and/or Codex CLI logged in with one or more config directories (`~/.claude`, `~/.claude-*`, `~/.codex`, `~/.codex-*`)

## Project structure

```
AIUsage/                 App: refresh, token refresh, notifications, detail window, settings, updates
AIUsageWidget/           Widget extension: reads the snapshot and draws the rings
Packages/AIUsageCore/    Shared models, response parsers, ring view, tests
Shared/                  String catalog (ko/en/ja) and link images
assets/                  Icon, title, and screenshots
scripts/build-app.sh     Release build → dmg (→ install)
docs/PLAN.md             Design notes (Korean)
```

## Notes

- The usage endpoints are undocumented and may change. Right-click an account and choose **View Response** to see the raw JSON.
- Codex tokens are not refreshed automatically. When one expires, the app shows the command to run once.

## Support

If you like this app, you can support it with a cup of coffee ☕

<a href="https://www.buymeacoffee.com/typ0s2d10" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/arial-yellow.png" alt="Buy Me A Coffee" height="50"></a>

---

<a id="korean"></a>

<p align="center">
  <a href="#ai-usage">English</a> · <b>한국어</b>
</p>

# AI Usage

여러 **Claude Code**·**Codex** 계정의 사용 한도를 활동 링으로 보여 주는 macOS **바탕화면 위젯**입니다. 터미널을 열지 않고도 어느 계정에 여유가 있는지 바탕화면에서 바로 확인할 수 있습니다.

<p align="center">
  <img src="assets/widgets.png" alt="Claude Code·Codex 위젯" width="100%">
</p>

## 기능

- 💍 **계정마다 게이지 하나, 게이지마다 링 3개** — 바깥 = 5시간 한도, 가운데 = 주간 한도, 안쪽 = 주간 Fable 한도. Codex는 5시간·7일 링입니다.
- 🧩 **Claude Code·Codex 위젯 따로** — small(계정 1개), medium(계정 3개), large(계정 3개 + 숫자).
- 🧮 **전체 계정 위젯** — **전체 계정 사용량** 위젯 하나에 Claude Code·Codex·Antigravity 계정을 함께 보여 줍니다(최대 4개).
- ⏱️ **적정 사용량·소진 예상** — 링과 막대는 배경, 적정 사용량(중간 톤, 리셋까지 고르게 쓸 때 지금 있어야 할 위치), 실사용량 세 겹입니다. 적정보다 많이 쓰면 적정 구간이 어둡게 겹쳐 보입니다. 상세 창은 현재 사용률, 적정 사용률, 남은 시간, 리셋 때 예상 사용률을 이번 창의 평균 속도로 보여 주고(100%를 넘으면 리셋 전에 소진, 값에 마우스를 올리면 설명이, ⓘ를 누르면 시간별 사용률·토큰 그래프와 소진 시각까지 큰 패널로 표시), 리셋 전에 다 쓸 것 같으면 large 위젯에 🔥 남은 시간이 뜹니다.
- 🔴 **경고 색** — 임계치(기본 90%)를 넘은 링은 빨갛게 바뀝니다. 회색 점선 게이지는 토큰 만료나 요청 실패입니다.
- 🔎 **계정 자동 탐지** — 기본 `~/.claude`·`~/.codex`와 `~/.claude-*`, `~/.codex-*` 설정 디렉토리를 찾습니다. 설정에서 켜고 끄고, 순서를 바꾸고, 삭제할 수 있습니다.
- 🗂️ **인증 환경 생성** — 설정에서 Claude Code·Codex의 계정별 폴더와 공통 설정을 구성합니다. 변경 미리보기와 백업을 제공하며, 로그인 전에도 새 환경을 계정 목록에 표시합니다.
- 🪐 **Antigravity** — `agy usage --json`에서 제공하는 한도를 표시합니다. 삭제한 계정은 **설정 → 계정 → 경로 추가…**에서 `~/.gemini` 또는 `~/.gemini/antigravity-cli`를 선택해 복구할 수 있습니다.
- 🔑 **토큰 자동 갱신** — Claude 계정마다 앱에서 한 번 로그인하면 앱이 자기 OAuth 세션을 스스로 유지합니다(CLIProxyAPI 방식). Claude Code 의 자격 증명은 건드리지 않습니다. Codex 토큰은 codex CLI 와 같은 방식으로 갱신합니다.
- 🔔 **알림** — 한도가 임계치를 넘을 때, Codex 워크스페이스 크레딧이 떨어질 때, 토큰 갱신이 실패할 때 한 번씩 알립니다.
- 🪟 **상세 창** — 모든 계정의 한도별 퍼센트, 남은 시간, 정확한 리셋 일시.
- ⬆️ **자동 업데이트** — 실행 시 GitHub 릴리즈를 확인하고 새 버전을 그 자리에서 설치합니다.
- 🌐 **다국어** — 한국어·영어·일본어.

<p align="center">
  <img src="assets/app.png" alt="상세 창" width="70%">
</p>

## 설치

### Homebrew

```bash
brew install --cask typostudio/tap/ai-usage
```

공증(notarization)을 받지 않은 앱이라 첫 실행이 Gatekeeper에 막히면 격리 속성을 한 번 제거하세요.

```bash
xattr -dr com.apple.quarantine /Applications/AIUsage.app
```

### 다운로드

[**최신 릴리즈**](https://github.com/TypoStudio/ai-usage/releases/latest)에서 `AIUsage-x.y.z.dmg`를 받아 열고, `AIUsage.app`을 **응용 프로그램** 폴더로 끌어다 놓으세요. 첫 실행 시 우클릭 → **열기**.

### 위젯 추가

1. **AI Usage**를 한 번 실행합니다. 계정을 찾아 2분마다 갱신을 시작합니다.
2. 바탕화면 우클릭 → **위젯 편집…** → **AI Usage** 검색.
3. **Claude Code 사용량**, **Codex 사용량** 위젯을 원하는 크기로 추가합니다.

앱은 계속 켜 두세요. 로그인 시 실행이 기본으로 켜져 있습니다. 위젯은 앱이 쓴 값을 보여 줄 뿐이라, 앱이 꺼지면 위젯에 **앱 실행 필요**가 뜹니다.

### CLI · MCP (앱 없이 조회)

앱 번들에 `aiusage` 명령이 들어 있습니다. 앱과 같은 로직으로 같은 값을 가져오므로, 앱이 떠 있지 않아도 스크립트나 에이전트가 사용량을 읽을 수 있습니다. `INSTALL=1 scripts/build-app.sh` 는 `~/.local/bin/aiusage` 로 링크해 주고, 아니면 `/Applications/AIUsage.app/Contents/Helpers/aiusage` 를 직접 부르면 됩니다.

```
aiusage            # 켜진 계정 전체를 JSON 으로 (snapshot.json 과 같은 형식)
aiusage claude     # 한 프로바이더만 (claude | codex | antigravity)
aiusage mcp        # MCP 서버(stdio). 도구 get_usage { provider? } 하나
```

MCP 설정 예 — Claude Code 는 `claude mcp add aiusage -- aiusage mcp`, 그 밖의 클라이언트는:

```json
{ "mcpServers": { "aiusage": { "command": "/Applications/AIUsage.app/Contents/Helpers/aiusage", "args": ["mcp"] } } }
```

토큰 갱신은 앱과 파일 잠금으로 조율하므로 둘을 동시에 써도 안전합니다.

## 인증 환경 설정

**설정 → 계정 → 인증 환경 설정…**에서 Claude Code 또는 Codex와 계정 이름을 선택한 뒤 변경 내용을 미리 보고 생성합니다. 적용 전에 실행 중인 CLI를 종료하십시오. 앱 자체의 사용량 갱신은 완료될 때까지 기다린 후 설정을 변경합니다.

지원하는 설정과 리소스만 공유하며 인증 정보와 계정별 세션은 분리합니다. 기존 파일과 충돌하면 덮어쓰지 않고 중단합니다. 완료 화면에서 백업 위치와 계정별 로그인 명령을 확인할 수 있습니다. Claude 디렉토리를 이동하면 경로에 연결된 키체인 항목이 달라져 다시 로그인해야 할 수 있습니다.

백업에서는 실행 중 생성되는 소켓과 이름 있는 파이프를 제외하고 `backup-manifest.txt`에 기록합니다. 인증 정보, 설정, 세션 파일, 심볼릭 링크는 백업하며, 이 파일들의 복사에 실패하면 설정을 중단합니다.

셸 헬퍼는 새 zsh 세션에서 불러오며, MCP 동기화와 계정 이메일 표시에는 `jq`가 필요합니다. Claude MCP 목록은 공통 `mcp.json`이 기준이며 전환·동기화 시 각 계정의 목록을 교체합니다. Codex가 `config.toml` 링크를 일반 파일로 바꾼 경우 다시 설정하기 전에 충돌을 확인하십시오.

## 동작 원리

- 앱이 각 계정의 자격 증명을 로컬에서 읽어 CLI와 같은 사용량 API를 부릅니다. Claude Code는 `api.anthropic.com/api/oauth/usage`, Codex는 `chatgpt.com/backend-api/wham/usage`입니다.
- Claude 자격 증명은 Claude Code가 저장한 그대로 `/usr/bin/security`로 키체인에서 읽으므로 키체인 허용 창이 추가로 뜨지 않습니다.
- 결과는 App Group 컨테이너의 스냅샷 파일에 씁니다. 샌드박스 위젯은 그 파일을 읽기만 합니다. **토큰은 스냅샷에 쓰지 않고 Mac 밖으로 나가지 않습니다.**
- 시간별 토큰 수는 Claude Code·Codex가 Mac에 남기는 세션 로그에서 읽습니다. 토큰 수만 쓰고 대화 내용은 쓰지 않으며, 사용률 기록도 Mac에만 저장합니다.
- Codex 링 위치는 필드 순서가 아니라 창 길이로 정합니다. 플랜마다 달라서 Team 플랜은 7일 창을 primary로 보냅니다.

## 소스에서 빌드

macOS 14 이상, Xcode 16 이상, [XcodeGen](https://github.com/yonaskolb/XcodeGen)(`brew install xcodegen`)이 필요합니다.
위젯 익스텐션은 팀 서명이 있어야 로드되므로 Apple Development 인증서가 필요합니다. 무료 Apple ID로도 됩니다. ad-hoc 서명으로는 안 됩니다.

```bash
INSTALL=1 ./scripts/build-app.sh      # 테스트, 빌드, dmg 생성, /Applications 설치, 실행
```

개발: `AIUSAGE_TEAM=<팀 ID> xcodegen generate && open AIUsage.xcodeproj`.
코어 로직 테스트: `cd Packages/AIUsageCore && swift test`.

## 요구 사항

- macOS 14 (Sonoma) 이상
- 설정 디렉토리(`~/.claude`, `~/.claude-*`, `~/.codex`, `~/.codex-*`)가 하나 이상 로그인된 Claude Code 또는 Codex CLI

## 프로젝트 구조

```
AIUsage/                 앱: 갱신, 알림, 상세 창, 설정, 업데이트
Packages/AIUsageCore/    AIUsageCore(모델·파서·위젯 공용), AIUsageFetch(자격 증명·토큰 갱신·조회), aiusage(CLI·MCP)
AIUsageWidget/           위젯 익스텐션: 스냅샷을 읽어 링을 그림
Packages/AIUsageCore/    공용 모델, 응답 파서, 링 뷰, 테스트
Shared/                  문자열 카탈로그(ko/en/ja), 링크 이미지
assets/                  아이콘, 타이틀, 스크린샷
scripts/build-app.sh     릴리즈 빌드 → dmg (→ 설치)
docs/PLAN.md             기획서
```

## 참고

- 사용량 API는 공개 문서가 없어 바뀔 수 있습니다. 계정을 우클릭해 **응답 보기**로 원본 JSON을 볼 수 있습니다.
- Codex 토큰은 401 을 받았을 때만 갱신해 `auth.json` 에 되씁니다. `~/.codex` 를 복사해 만든 디렉토리끼리는 갱신 토큰이 같아, 한쪽이 갱신하면 다른 쪽 로그인이 풀릴 수 있습니다.

## 후원

이 앱이 마음에 드신다면 커피 한 잔으로 응원해 주세요 ☕

<a href="https://www.buymeacoffee.com/typ0s2d10" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/arial-yellow.png" alt="Buy Me A Coffee" height="50"></a>
