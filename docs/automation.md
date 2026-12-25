# ホスト更新の仕組み（remote-complete / local-apply）

このホストのグローバル導入は **「判断は GitHub、適用はホスト」** で動かします。
ホストは版を決めません。**宣言（`public`）を pull して、そのとおりに適用するだけ**です。

## 原則

1. **更新の判断は GitHub 側で完結させる。** Renovate と `winget-outdated.yml` だけが版を上げる。
2. **ホストは宣言に従うだけ。** `mise upgrade` / `winget upgrade --all` / 各 CLI の self-update は使わない。
3. **宣言は厳密 pin。** `latest`・範囲指定・ブランチ ref は CI が拒否する（例外は APM 管理の2件のみ）。

## 全体の流れ

```
[source: ローカル専用・remote なし]
    │  tools/sync.ps1（capture → sanitize → commit → push）
    ▼
[public: GitHub のミラー]  ── CI（validate / lint / skills） ──┐
    │                                                          │
    │  Renovate / winget-outdated が PR を作り、CI 通過でマージ ┘
    │
    ▼  git -C public pull --ff-only（tools/run-task.ps1 -Task update）
[host: 適用]  mise install → skills-apply → winget configure（管理者）→ verify-host
```

`public/` が**ホストが pull する当のもの**であり、CI が見ているものと同じです（検証対象＝適用対象）。

## 更新の担当

| 対象 | 誰が上げるか | トリガー | 反映先 |
|---|---|---|---|
| mise ツール | Renovate（`mise` マネージャ） | 平日 6:00 前 / 2日ルール / minor・patch は automerge | `mise/mise.toml`、`relock.yml` が `mise.lock`（push は App トークン） |
| GitHub Actions | Renovate（`pinDigests`） | 同上 | 各ワークフローの `uses:`（SHA 固定） |
| Skills（タグ / SHA 固定） | Renovate（`apm` マネージャ） | 同上 | `skills/apm.yml`、`skills-relock.yml` が lock（push は App トークン） |
| Skills（**タグ無しの2件**） | **APM**（`apm update` / `skills-apply.ps1 -Lock`） | 手動、または relock | `apm.lock.yaml` の `resolved_commit` |
| winget DSC | `winget-outdated.yml` | 週次（windows ランナー） | `winget/host.dsc.yaml` |

Renovate の設定は `renovate.json`（`rangeStrategy: pin` / `pinDigests: true` / `minimumReleaseAge: 2 days`）。
脆弱性アラートだけは schedule・2日ルール・Dashboard 承認を迂回して即 PR・即マージです。
mise / APM の lock は Mend hosted の Renovate では更新できないため **`skipArtifactsUpdate: true`** にし、`relock.yml` / `skills-relock.yml` に任せています。

## ホスト側（ローカル）の操作

```powershell
pwsh -File tools/run-task.ps1 -Task check    # 読み取りのみ（差分・ドリフト表示）
pwsh -File tools/run-task.ps1 -Task update   # public pull → mise → skills → winget → verify
pwsh -File tools/run-task.ps1 -Task verify   # 検証のみ（.agent/update-report.json）
```

- `winget` の適用は**管理者権限が必要**。非管理者では警告してスキップします（その場合 `verify` は winget 乖離で失敗します）。
- 失敗時の AI フォールバック: `-AiFallback`（エージェント定義は `.opencode/agents/host-fixer.md`、許可リスト方式）。

## CI が守っているもの

`validate` と `lint` はPRとmainへのpushで変更ファイルを判定します。miseはホスト宣言と検証処理、pathctlは自身のソース・テスト、Actions LintはActions定義・Lint処理が変わったときに実行します。CI用の `mise.toml` / `mise.lock` や共通処理が変わった場合は全検査を実行します。手動実行も全検査を対象にします。

秘密情報・PII検査は全変更で実行します。ジョブごとに必要なツールだけを導入し、miseのホスト検証は一時的なglobal設定と作業ディレクトリを使います。ホスト宣言とプロジェクト宣言の版が異なっても、互いのロックを参照しません。APMの通常検査は `install --frozen` で保存済みロックを使い、ロックの再生成はrelockだけが行います。

CIが使うmise本体の版は、`.github/actions/mise-setup` が `winget/host.dsc.yaml` の `jdx.mise` から読み取ります。workflow側に版を書かないため、`winget-outdated.yml` がDSCを更新すればCIも同じ版に追随し、ホストとCIのmiseがずれません。APM CLI は `mise/mise.toml` の `github:microsoft/apm`（`mise.lock` の sha256 で検証）を CI でも mise-setup で入れ、`tools/ci/install-apm.ps1` が場所を確かめます。版を固定しないとCIだけ最新へ上がり、ホストで生成した `apm.lock.yaml` が content hash 不一致で拒否されます。

`validate result` / `lint result` は、選ばれた検査の失敗・取消や変更判定の失敗を検出します。ブランチ保護の必須チェックはこの集約結果を指定してください。移行中は既存のジョブ名も保持します。workflow全体をパス条件で省略せず、対象外のジョブだけをスキップするため、必須チェックが未実行のまま待ち続ける状態を避けられます。

Renovateの更新は、major・minor・patch・pin・digest・ロック保守を自動マージの対象にしています。majorは個別PRとし、Dashboardでの事前承認は求めません。固定バージョンとリリース経過時間の制限は維持します。GitHub側では、必須レビューを要求せず、必要なCIの成功を必須にしてください。CIの設定変更だけではGitHub側の保護設定は変わりません。

winget更新も `relock` EnvironmentのAppトークンでPRを作り、自動マージを有効にします。`GITHUB_TOKEN` を代替として使わないため、更新PRの実行承認待ちを避けます。AppのClient IDと秘密鍵の登録は初回のみ必要です。

Skillsのロック更新は `skills/apm.yml` の変更だけで起動します。検証スクリプトやworkflowの変更は通常のSkills検査・Actions Lint・回帰テストで確認し、依存更新やAppトークン発行を起動しません。

| 守る対象 | 場所 |
|---|---|
| 厳密 pin（`latest` / 範囲 / ブランチ ref の拒否） | `validate.yml` → `tools/ci/lint-pins.py` |
| `uses:` の SHA 固定 | `lint.yml` → `tools/lint/actions.ps1`（pinact） |
| lock のドリフト | `validate.yml`（mise）/ `skills.yml`（APM） |
| lock の再生成 | `relock.yml`（mise）/ `skills-relock.yml`（APM）。PR ブランチへの push は relock 用 GitHub App のトークンで行い、`github-actions[bot]` の push による `action_required`（承認待ち）を避ける |
| PII・秘密情報 | `lint.yml`（depii / betterleaks / secretlint / hygiene） |
| winget DSC の乖離 | `healthcheck.yml`（週次・windows ランナー） |

## 例外と既知の穴

| 項目 | 状態 |
|---|---|
| **msstore**（3 件: PowerShell / WSL / Ubuntu） | Store が自動更新するため比較対象外（ポリシー上信頼済み）。`9MZ1SNWT0N5D` / `9P9TQF7MRM4R` / `9PDXGNCFSCZV`。ngrok は 2026-11-24 に削除。 |
| **winget pin** | 版を固定し、成果物の SHA256 は winget が manifest で照合する（**自前 lock は持たない**：運用コストを優先）。Docker Desktop は自己更新を OFF にして DSC を唯一の更新経路にする（Store 掲載の `XP8CBJ40XLBWKX` は MSIX ではなく Win32 配布のため msstore にはしない）。 |
| **自己更新アプリ**（T3 Code desktop） | ベンダー配布で自己更新する。DSC に入れると古いマニフェストへダウングレードするため、`exceptions.tsv` に登録し、`verify-host` が存在と Authenticode 署名（T3 Tools Inc）を確認する。CLI は mise `npm:t3`。 |
| **`#main` の2件**（`nushell/nu_scripts` / `mizchi/explainer`） | 上流にタグが無い。Renovate は追えないので **APM 管理**（`apm update` で lock を再解決）。許可リストは `lint-pins.py` の `APM_BRANCH_REF_ALLOW`。 |
| **削除（2026-11-28）** | fd / OpenSSL は「発行元の強い検証経路が無い」ため管理対象から外した（利用停止）。curl は OS 標準の `C:\Windows\System32\curl.exe`（Microsoft 署名・Windows Update）へ移行。 |
| **APM / rust（2026-11-28）** | APM は winget（未署名 EXE）から **mise の `github:microsoft/apm`（checksum sha256）** へ移行。Rust を使わないため `rust`（mise）と `rustup`（winget）は削除。 |
| **ローカルの `mise lock`** | GitHub API（attestation / release）を使うため、**`GITHUB_TOKEN` が無いと 403（レート制限）で失敗**する。`ghtkn exec -- pwsh -File tools/ci/mise-verify.ps1 -Lock` のようにトークンを渡して実行する。 |
| **開発シェルの pwsh** | T3/opencode の `shell` は **Windows PowerShell 5.1**（安定）。スクリプトは `pwsh` を明示して呼ぶ。Store/MSIX の pwsh は保守中に一時的に `Access denied` になることがあり、その場合は `Get-AppxPackage Microsoft.PowerShell \| Reset-AppxPackage` で復旧する。 |
| **自己更新 CLI**（`t3 update` / `opencode upgrade` / `uv self update` など） | mise の外に実体を作る。`pathctl audit` で検出できるが `verify` には未組み込み。 |
| **Antigravity CLI**（`agy` / winget portable 1.5.18） | 既定で自己更新するため、**User 環境変数 `AGY_CLI_DISABLE_AUTO_UPDATE=1` で上流の更新を止める**（`tools/apply.ps1` が設定し、`verify-host` の `agy-self-update` が検査）。更新は winget（Renovate → PR → DSC）だけを通す。winget の ARP 版は 1.5.18 のままなので実版は `agy --version` で確認する。 |
| **fastsh**（`github:QwinkleTee/fastsh`） | `fastsh update` が exe をその場で差し替える（自動では走らない・止める設定は無い）。**使わない**。`verify-host` の `fastsh-binary` が実体の sha256 を `mise.lock` と照合し、既定の `fastsh install` が作る `%LOCALAPPDATA%\fastsh` の複製も検出する。エージェント連携は `fastsh install --binary <mise の shim>`（`winget-vs-mise.md §12`）。 |
| **source → public の同期** | `tools/sync.ps1` が唯一の経路。source は remote を持たないため、CI からは同期ズレを検出できない。 |

## 運用ルール（1行）

> 更新は必ず PR → マージ → `pull` の順。ホストで版を上げるコマンドは使わない。
