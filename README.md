# dotfiles

macOS 向けの個人設定ファイル管理リポジトリ。  
[XDG Base Directory Specification](https://specifications.freedesktop.org/basedir-spec/latest/) に準拠して管理している。

## 動作環境

- macOS
- Shell: zsh
- Neovim >= 0.10

## セットアップ

### 1. Homebrew のインストール

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/homebrew/install/HEAD/install.sh)"
```

### 2. dotfiles のクローンとセットアップ

```bash
git clone https://github.com/ksip9012/dotfiles.git ~/.dotfiles
cd ~/.dotfiles
./install.sh
```

`install.sh` は以下を一括実行する。

- Homebrew パッケージのインストール（`Brewfile` が変更されている場合のみ）
- カラーパレットファイルの生成（`theme/palette.lua` → starship・eza）
- git ユーザー情報のセットアップ（`~/.config/git/local` が未作成の場合のみ対話入力）
- シンボリックリンクの作成と検証

リンク先にすでに実体のファイル・フォルダがある場合は、消さずに `<元の名前>.backup.<日時>` に移してからリンクを張る。すでにシンボリックリンクがある場合は、そのまま張り替える。

## 管理している設定

### シェル・プロンプト

| ツール | 用途 |
|---|---|
| zsh | シェル設定・補完・履歴 |
| [sheldon](https://sheldon.cli.rs/) | zsh プラグイン管理（`zsh-defer` で遅延ロード） |
| [starship](https://starship.rs/) | プロンプト（バイナリ mtime キャッシュで高速起動） |
| [mise](https://mise.jdx.dev/) | ランタイムバージョン管理（Python・Node.js）（キャッシュで高速起動） |

### エディタ・ターミナル

| ツール | 用途 |
|---|---|
| [Neovim](https://neovim.io/) | エディタ（lazy.nvim / LSP / conform.nvim） |
| [WezTerm](https://wezfurlong.org/wezterm/) | ターミナル（`~/.config/wezterm/wezterm.lua`） |
| `devwatch` | 2枚目のモニターで眺める 4分割の画面を、今のフォルダで新しいウィンドウに開く（左上: claude-activity / 右上: [lazygit](https://github.com/jesseduffield/lazygit) / 左下: [btop](https://github.com/aristocratos/btop) / 右下: 時計と、そのフォルダの Claude Code の会話の一覧（`claude/hooks/claude-sessions.sh`））。同じフォルダの画面があればそこへ移る（`wezterm/devwatch.sh`） |

### モダン CLI ツール（エイリアス設定済み）

| コマンド | ツール | 代替対象 |
|---|---|---|
| `cat` | [bat](https://github.com/sharkdp/bat) | `cat` |
| `ls` / `ll` / `lt` | [eza](https://eza.rocks/) | `ls` |
| `cd` / `cdi` | [zoxide](https://github.com/ajeetdsouza/zoxide) | `cd` |
| `grep` | [ripgrep](https://github.com/BurntSushi/ripgrep) | `grep` |
| `du` | [dust](https://github.com/bootandy/dust) | `du` |
| `ps` | [procs](https://github.com/dalance/procs) | `ps` |
| `top` | [bottom](https://github.com/ClementTsang/bottom) | `top` |
| `rm` | [rip](https://github.com/nivekuil/rip) | `rm`（ゴミ箱送りで復元可能） |
| `git diff` | [delta](https://github.com/dandavison/delta) | git pager |

その他インストール済み: `fd` / `fzf` / `xh` / `sd` / `hyperfine`

### その他

| ツール | 用途 |
|---|---|
| git | グローバル設定（delta pager・エイリアス） |
| [gh](https://cli.github.com/) | GitHub CLI 設定（`~/.config/gh/config.yml`） |
| [Claude Code](https://claude.ai/code) | 設定・CLAUDE.md（スキルは別リポジトリ [agent-skills](https://github.com/ksip9012/agent-skills) で管理） |
| [Antigravity CLI](https://antigravity.google/product/antigravity-cli) | グローバルルール（AGENTS.md） |
| VS Code | キーバインド・設定 |
| [AeroSpace](https://github.com/nikitabobko/AeroSpace) | タイルウィンドウマネージャ |
| [newsboat](https://newsboat.org/) | RSS リーダー |

## アーキテクチャ

### シンボリックリンク構造

| dotfiles パス | リンク先 |
|---|---|
| `zsh/.zshrc` | `~/.zshrc` |
| `zsh/.zsh.d/` | `~/.zsh.d/` |
| `nvim/` | `~/.config/nvim/` |
| `starship/.starship.toml` | `~/.config/starship.toml` |
| `sheldon/` | `~/.config/sheldon/` |
| `mise/` | `~/.config/mise/` |
| `wezterm/wezterm.lua` | `~/.config/wezterm/wezterm.lua` |
| `git/.config/git/config` | `~/.config/git/config` |
| `claude/settings.json` | `~/.claude/settings.json` |
| `claude/CLAUDE.md` | `~/.claude/CLAUDE.md` |
| `claude/rules/` | `~/.claude/rules/` |
| `claude/hooks/` | `~/.claude/hooks/` |
| `antigravity/AGENTS.md` | `~/.gemini/config/AGENTS.md` |
| `gh/config.yml` | `~/.config/gh/config.yml` |

### zsh 設定の分割構造

`.zshrc` は `zsh/.zsh.d/` 内の `*.zsh` をファイル名の番号順に読み込む。

| ファイル | 内容 |
|---|---|
| `00_path.zsh` | PATH・XDG 変数定義 |
| `01_command_input.zsh` | 履歴・補完オプション |
| `02_alias.zsh` | エイリアス・関数定義 |
| `03_env.zsh` | 環境変数 |
| `04_fzf.zsh` | fzf 設定（ripgrep 連携） |
| `05_zoxide.zsh` | zoxide 初期化 |
| `06_eza.zsh` | LS_COLORS（パレットから自動生成） |

`mise` と `starship` の初期化はバイナリの更新日時をキーにキャッシュし、毎回のサブプロセス起動を省略している（`~/.cache/zsh/` に保存）。

### Neovim 設定

- プラグイン管理: `lazy.nvim`（`nvim/lua/plugins.lua`）
- LSP: Neovim 0.10+ ビルトイン `vim.lsp.config` / `vim.lsp.enable`（`nvim/lua/lsp/init.lua`）
- LSP サーバー: Ruff（Python lint/format）・Pyright（Python 型チェック）・LuaLS（Lua）
- フォーマッタ: `conform.nvim`（保存時自動フォーマット）

| 言語 | フォーマッタ |
|---|---|
| Python | Ruff（LSP 経由） |
| Lua | stylua |
| Markdown / JS / TS / JSON / YAML / HTML / CSS | prettier |

### カラーパレット

`theme/palette.lua` が唯一の定義元（base16 形式）。色を変更した場合は以下を実行する。

```bash
python3 theme/generate.py
```

以下のファイルが自動生成される。

| 生成ファイル | 用途 |
|---|---|
| `starship/.starship.toml` の `[palettes.custom]` | starship プロンプト |
| `zsh/.zsh.d/06_eza.zsh` | eza / ls の色（hex → ANSI RGB 変換） |
| `theme/palette.toml` | 参考用 |

### Homebrew 管理

`Brewfile` は手動編集せず、`mbrew` エイリアスで一括メンテナンス後に自動更新する（`brew bundle dump --force`）。

## 開発のひな形と決めごと

| パス | 中身 |
|---|---|
| `templates/` | 新しいプロジェクトに置く土台。共通（`common/`: CI・`dependabot.yml`・pre-commit・`.gitignore`・ADR のテンプレート）と言語ごと（`python/`: `mise.toml`・`pyproject.toml` など、`go/`: `mise.toml`・`go.mod` など、`rust/`: `mise.toml`・`Cargo.toml` など）。使い方は `templates/README.md` |
| `decisions/` | dotfiles の設計の決めごと（ADR。1決定 1ファイル） |

チェック（lint・format・型チェック・テスト）は各プロジェクトの `mise.toml` の `[tasks.check]` に書き、手元・pre-commit・CI で同じ `mise run check` を動かす（`decisions/0003`）。

## CI

GitHub Actions で PR・main push 時に以下を自動検証する。

| ジョブ | 内容 |
|---|---|
| shellcheck | `install.sh` のシェルスクリプト検証 |
| luacheck | `nvim/lua/` の Lua 構文チェック |
| Brewfile syntax | `ruby -c Brewfile` で構文検証 |
| python template | `templates/` を変えたときだけ。ひな形を写したサンプルで `mise run check` が通るか |
| go template | python template と同じ（Go のひな形） |
| rust template | python template と同じ（Rust のひな形） |

## トラブルシューティング

**シンボリックリンクが壊れている**

```bash
./install.sh  # verify セクションで ❌ が表示される
```

**mise / starship が正常に動かない**

キャッシュを削除して再生成する。

```bash
rm ~/.cache/zsh/mise_init.zsh ~/.cache/zsh/starship_init.zsh
zsh  # 次回起動時に自動再生成
```

**Brewfile のハッシュキャッシュをリセットしたい**

```bash
rm ~/.cache/dotfiles/brewfile.sha256
./install.sh
```

## 言語別メモ

### python

- 開発環境は `templates/python/` のひな形のとおり（mise + uv、ruff、pyright、pytest）
- 型チェッカーには `pyright` を利用
- `ty` が 1.0 になったら置き換えを考える

### go

- 開発環境は `templates/go/` のひな形のとおり（mise、gofmt・go vet・go test。依存とキャッシュはプロジェクトの `.go/` に閉じ込める）

### rust

- 開発環境は `templates/rust/` のひな形のとおり（mise、cargo fmt・clippy・cargo test。clippy と rustfmt は mise の components で入れる）
