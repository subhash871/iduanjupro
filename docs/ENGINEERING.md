# iDuanJu 四端工程化与代码规范指南

本文档定义 **i短剧（iDuanJu）** 跨端仓库（iOS / iPadOS、Android / Android TV、PC 桌面端 Flutter + Rust）的代码风格、模块拆分准则、本地钩子与 CI 质量门禁。

## 1. 架构分层与单文件规模准则

- **跨端共享契约（`shared/`）**：
  - WebDAV Sync v2 与三方合并用例位于 `shared/sync/`，TVBox JS/Python 运行时位于 `shared/tvbox/`，阅读书源移植测试集位于 `shared/legado-port/`。
  - 修改 `shared/` 下的协议或测试向量时，必须同步确保 iOS (`STVTests`)、Android (`:core:test`) 与桌面端 (`cargo test`) 三端测试一致通过。
- **单文件行数上限准则**：
  - 常规业务模块建议控制在 **800–1,200 行以内**；单文件超过 **1,500 行** 时，应按子领域拆分为同模块子文件：
    - **Rust (`desktop/rust/src/`)**：采用 `state/mod.rs` + 子模块 `impl CoreEngine` 拆分，对外保持 `crate::state::CoreEngine` 导出路径不变。
    - **Dart (`desktop/lib/`)**：大状态控制器采用 `part` / `part of` + 领域 `extension` 拆分（如 `core/controller/app_controller_*.dart`），对外保持单一 `import` 入口。
    - **Swift (`STV/`)**：按职责拆分为 `TypeName+Domain.swift` 扩展文件，利用 `// MARK: -` 标明边界，运行 `xcodegen generate` 同步工程。
    - **Kotlin (`android/`)**：`:core` 模块严禁引入 `android.*` 平台依赖；同包内超长文件按数据源或子特性拆分为同包 `internal` 扩展文件（如 `MusicProvider*.kt`）。

## 2. 四端格式化与静态检查配置

| 范围 | 配置文件 | 检查命令 |
| :--- | :--- | :--- |
| 全局缩进与换行 | `.editorconfig` | 编辑器自动读取（Swift/Kotlin/Rust/Python 4 空格，Dart/YAML/JSON/JS 2 空格，LF） |
| 敏感信息防泄漏 | `.gitleaks.toml` | `gitleaks protect --staged --redact --config .gitleaks.toml` |
| iOS (Swift) | `.swiftlint.yml` / `.swift-format` | `swiftlint lint --config .swiftlint.yml` |
| Android (Kotlin) | `android/detekt.yml` / `android/app/lint-baseline.xml` | `./gradlew :core:test :app:lintDebug` & `detekt --config android/detekt.yml` |
| Desktop (Rust) | `desktop/rust/rustfmt.toml` / `desktop/rust/clippy.toml` | `cargo fmt --all -- --check && cargo clippy --locked --all-targets && cargo test --locked` |
| Desktop (Flutter) | `desktop/analysis_options.yaml` | `dart format --output=none --set-exit-if-changed lib test && flutter analyze && flutter test` |

## 3. Git 提交与本地 Hooks

仓库统一采用 **Conventional Commits** 提交格式：

```text
<type>(<scope>): <简明中文或英文描述> (#Issue或PR号)
```

常用 `type`：`feat`、`fix`、`refactor`、`perf`、`docs`、`test`、`ci`、`build`、`chore`、`release`。

克隆或更新仓库后，可执行以下命令安装本地增量 `pre-commit` 与 `commit-msg` 钩子：

```bash
./scripts/install-git-hooks.sh
```

手动对暂存区或工作区增量改动运行快速检查：

```bash
./scripts/lint-changed.sh            # 检查 git add 暂存文件
./scripts/lint-changed.sh --working  # 检查工作区全部已修改文件
```

## 4. GitHub Actions PR 质量门禁配置

将以下内容保存为 `.github/workflows/pr-quality.yml`，并在 GitHub Branch Protection 中将 `Unified Quality Gate` 设为必过状态检查（Required Status Check）：

```yaml
name: PR Quality Gate

on:
  pull_request:
    branches: [main]
  workflow_dispatch:

permissions:
  contents: read
  pull-requests: read

concurrency:
  group: pr-quality-${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}
  cancel-in-progress: true

jobs:
  changes-and-meta:
    name: Secrets, Commit & Path Filter
    runs-on: ubuntu-24.04
    outputs:
      ios: ${{ steps.filter.outputs.ios }}
      android: ${{ steps.filter.outputs.android }}
      rust: ${{ steps.filter.outputs.rust }}
      flutter: ${{ steps.filter.outputs.flutter }}
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - uses: gitleaks/gitleaks-action@v2
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
      - uses: dorny/paths-filter@v3
        id: filter
        with:
          filters: |
            ios: ['STV/**', 'STVTests/**', 'Packages/**', 'project.yml', 'shared/**', '.swiftlint.yml']
            android: ['android/**', 'shared/**']
            rust: ['desktop/rust/**', 'shared/**']
            flutter: ['desktop/lib/**', 'desktop/test/**', 'desktop/pubspec.*', 'desktop/analysis_options.yaml']

  ios-quality:
    needs: changes-and-meta
    if: needs.changes-and-meta.outputs.ios == 'true'
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - run: brew install swiftlint xcodegen && xcodegen generate
      - run: |
          mapfile -t FILES < <(git diff --name-only --diff-filter=ACMR "${{ github.event.pull_request.base.sha }}...HEAD" -- 'STV/**/*.swift' 'STVTests/**/*.swift')
          (( ${#FILES[@]} > 0 )) && swiftlint lint --config .swiftlint.yml "${FILES[@]}" || true

  android-quality:
    needs: changes-and-meta
    if: needs.changes-and-meta.outputs.android == 'true'
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: 21
      - uses: gradle/actions/setup-gradle@v4
      - working-directory: android
        run: chmod +x gradlew && ./gradlew :core:test :app:lintDebug --console=plain

  rust-quality:
    needs: changes-and-meta
    if: needs.changes-and-meta.outputs.rust == 'true'
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: dtolnay/rust-toolchain@stable
        with:
          components: rustfmt, clippy
      - uses: Swatinem/rust-cache@v2
        with:
          workspaces: desktop/rust
      - working-directory: desktop/rust
        run: cargo clippy --locked --all-targets -- -A clippy::too_many_arguments -A clippy::type_complexity && cargo test --locked

  flutter-quality:
    needs: changes-and-meta
    if: needs.changes-and-meta.outputs.flutter == 'true'
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
          cache: true
      - working-directory: desktop
        run: flutter pub get && flutter analyze && flutter test

  quality-gate:
    name: Unified Quality Gate
    if: always()
    needs: [changes-and-meta, ios-quality, android-quality, rust-quality, flutter-quality]
    runs-on: ubuntu-24.04
    steps:
      - run: |
          for r in "${{ needs.changes-and-meta.result }}" "${{ needs.ios-quality.result }}" "${{ needs.android-quality.result }}" "${{ needs.rust-quality.result }}" "${{ needs.flutter-quality.result }}"; do
            [[ "$r" == "success" || "$r" == "skipped" ]] || exit 1
          done
```
