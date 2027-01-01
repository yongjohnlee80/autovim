# AutoVim

An opinionated Neovim config built around AI pair programming (Claude Code + Codex), purpose-built for TypeScript and Go, with macOS and every mainstream Linux family served from one branch.

## Installation

```bash
curl -fsSL https://raw.githubusercontent.com/yongjohnlee80/autovim/main/install.sh | bash
```

The installer identifies your OS, installs the baseline dependencies, backs up any existing `~/.config/nvim` to a timestamped `*.bak-…` directory, clones the repo, and runs a headless `Lazy sync` so your first launch is already warmed up.

**Supported platforms.** macOS (Homebrew), and the four Linux families below **including their derivatives** — detection reads `ID` and then `ID_LIKE` from `/etc/os-release`, so a respin that declares its parent is recognised without AutoVim having to know its name:

| Family | Package manager | Recognised by |
|---|---|---|
| Arch | `pacman` | Arch, Manjaro, EndeavourOS, CachyOS, Garuda, ArcoLinux, … |
| Debian / Ubuntu | `apt` | Debian, Ubuntu, Pop!_OS, Mint, Zorin, elementary, KDE neon, Raspberry Pi OS, … |
| Fedora / RHEL | `dnf` | Fedora, Nobara, Rocky, AlmaLinux, RHEL, CentOS, … |
| openSUSE / SUSE | `zypper` | Tumbleweed, Leap, SLES, … |

A distribution that declares no recognisable `ID_LIKE` is **named as unidentified** rather than guessed at — the installer tells you exactly which packages to install and to re-run with `AUTOVIM_SKIP_DEPS=1`. Running the wrong package manager is worse than an honest refusal.

On every Arch-family distribution, including Omarchy, AutoVim installs only its requested packages with `pacman -S --needed`. It does **not** refresh package databases or perform a system upgrade. If an update is needed, run your distro's normal update flow yourself first; on Omarchy, `omarchy update` includes its snapshot and migrations. Then rerun AutoVim's installer.

**`mise` is preferred when you have it.** If [`mise`](https://mise.jdx.dev) is on your `PATH`, the dev tools — `neovim`, `ripgrep`, `fd`, `fzf`, `tmux`, `pandoc`, `go` — are installed through it, so every platform gets the same upstream versions instead of whatever its distro froze. The rest (`git`, a C compiler, `curl`, `rsync`) always comes from the system package manager, because mise does not carry them. If mise cannot provide a given tool, that one tool falls back to the distro package; the others still come from mise. `AUTOVIM_NO_MISE=1` opts out entirely.

**Neovim 0.11.2 or newer is required.** Not a soft preference: LazyVim aborts
outright below it — it prints `LazyVim requires Neovim >= 0.11.2`, waits for a
keypress and quits, so an older Neovim gives you an editor that will not start.
`install.sh` enforces this on **every** platform after installing dependencies —
not just Debian, which is where the check used to live. If what landed is still
too old it installs a current Neovim via snap on Debian/Ubuntu, and otherwise
tells you to use `mise use -g neovim@latest`, which needs no root.

**One branch, every platform.** AutoVim used to ship a branch per environment (`main`, `mac-os`, `omarchy`) and install whichever matched. All of that now lives on `main` and is selected at runtime by [`lua/utils/platform.lua`](lua/utils/platform.lua), so macOS still gets its Mason-free `gopls` and Omarchy boxes still follow the system theme — from the same commit everyone else runs. OS detection in `install.sh` survives only to pick the right *system packages*, which genuinely differ per distro. See [Platform Behaviour](#platform-behaviour).

The old `mac-os` and `omarchy` branches are **frozen at `v0.3.29`** rather than deleted, so existing checkouts keep working. They receive nothing from `v0.4.0` onward. Running `update.sh` on one of them migrates it to `main` and tells you it is doing so.

Override the defaults with env vars:

```bash
AUTOVIM_BRANCH=main AUTOVIM_SKIP_DEPS=1 \
  curl -fsSL https://raw.githubusercontent.com/yongjohnlee80/autovim/main/install.sh | bash
```

`AUTOVIM_BRANCH` tracks a non-default branch (forks / testing), `AUTOVIM_REPO` installs from a fork, `AUTOVIM_SKIP_DEPS=1` skips the system-package step if you've already installed neovim (**≥ 0.11.2** — see below), ripgrep, fd, fzf, git, gcc, curl, and go yourself.

### Upgrading to v0.3.0 — run `:Lazy update` first

v0.3.0 is the AutoVim family migration to [auto-core.nvim](https://github.com/yongjohnlee80/auto-core.nvim) (`auto-agents` → `^0.2.0`, `auto-finder.nvim` → `^0.2.0`, `auto-core.nvim` newly pinned to `^0.1.0`). The plugins are tightly coupled across the version boundary — panel singleton markers, `winfixbuf` protection, the editor-window-floor invariant, and `b:auto_core_panel_owner` buffer-leak guard are all introduced together.

**If your existing checkout has a stale `lazy-lock.json`, lazy.nvim will not roll forward on its own.** The symptom is a half-upgraded family: `auto-finder` lands on v0.2.0 (sets `winfixbuf=true` on its panel) while `auto-agents` is still on v0.1.x (no panel singleton, no editor-floor invariant). That mismatch produces, in order:

- The auto-agents panel taking up the whole workarea on first `<F5>` (no editor window exists, `botright vsplit` fills available columns).
- `E1513: Cannot switch buffer. 'winfixbuf' is enabled` at `auto-agents/init.lua:1260` on the next `<F5>` (panel inherited `winfixbuf` from the auto-finder vsplit).
- `E444: Cannot close last window` at `auto-agents/init.lua:567` when toggling the panel closed (no editor-floor scratch keeping the layout from collapsing).
- Files opened from auto-finder landing in the auto-finder panel itself (missing `w:auto_agents_panel` marker confuses neo-tree's `winfixbuf`-fallback rescan).

**Fix:** run

```vim
:Lazy update
```

then quit and relaunch nvim. Confirm `lazy-lock.json` now pins `auto-agents`, `auto-core.nvim`, and `auto-finder.nvim` together; all three sit on their `^0.x.0` lines. Fresh installs via `install.sh` already pull the right pins; this note is only for users upgrading an existing checkout.

### Upgrading from v0.3.7 — `<C-q>` lazysql is now opt-in

v0.3.10 retired the stock `<C-q>` lazysql float as AutoVim's default SQL surface. The workflow as of **v0.4.0** is [autodb](https://github.com/yongjohnlee80/autodb) — a Go backend I wrote, driven from `<leader>D*` and surfaced in the auto-finder panel's **dbase section**. `nvim-dbee` held that role briefly in the 0.3 line and is **fully removed in v0.4.0**: autodb owns connection storage, users, roles and at-rest encryption on its own backend, so the finder no longer carries a vault of its own. See [SQL Without Leaving Neovim](#sql-without-leaving-neovim).

**Existing users keep `<C-q>` automatically.** Re-running `install.sh` (which invokes `update.sh` on an existing checkout) triggers a one-shot v0.3.10 migration that seeds `lua/custom/plugins/lazysql.lua` with the deprecated `<C-q>` binding when your pre-overlay tree had the stock lazysql spec. The migration is idempotent and respects manual edits under `lua/custom/`. Fresh installs from v0.3.10 onwards don't get lazysql at all — `install.sh` no longer `go install`s the binary, so `<C-q>` is opt-in (drop your own `lua/custom/plugins/lazysql.lua` if you want it back).

## Running AutoVim (tmux-backed sessions)

`install.sh` ships an `autovim` CLI (symlinked to `~/.local/bin/autovim` from `~/.config/nvim/autovim.sh`) that wraps `tmux` + `nvim` into named, persistent workspaces. **Prefer this over plain `nvim`** when starting a coding session — the tmux session survives terminal shutdowns, SSH drops, and accidental window closes, so you can resume exactly where you left off (buffers, marks, jumps, agent slots, undo history all intact).

```bash
autovim new                    # one-time: prompts for name + working dir
autovim <name>                 # start or reattach a workspace (idempotent)
autovim ls                     # list workspaces + which are alive
autovim mem                    # RSS per live session (handy when nvim memory creeps)
autovim edit <name>            # rename or repoint a workspace
autovim kill <name>            # kill the live session (keeps the entry)
autovim rm <name>              # remove the workspace + kill its session
```

A typical day: `autovim foo` in the morning attaches the long-lived tmux session for project `foo` with nvim already open. Close the terminal at end of day; tmux + nvim keep running in the background. Next morning, `autovim foo` again drops you straight back where you were.

The workspace registry lives at `~/.config/autovim/workspaces.tsv` — one tab-separated `<name>\t<dir>` line per workspace. Edit by hand or via `autovim edit`. Requires `tmux` (installed by `install.sh`); if `~/.local/bin` isn't on your `$PATH`, `install.sh` prints the `export PATH=...` line to add to your shell rc.

### When the session *doesn't* survive

The durability above has **one real exception**, and it is worth knowing before
you rely on it: the session survives the *client* dying — terminal, SSH, window.
It does **not** survive the *machine* running out of memory.

Every tmux pane runs in its own transient `tmux-spawn-*.scope`, and systemd's
user-manager default is `DefaultOOMPolicy=stop`. So when the kernel OOM-kills
**any one process** in a pane — a compile, `gopls`, a test binary — systemd tears
down the **whole scope**: nvim, the agent slots, everything. The session is gone,
along with exactly the state the paragraph above promises.

It bites hardest in the workload AutoVim is built for: several workspaces each
running compiles, an LSP over a monorepo, debug sessions, test suites and an
agent fleet. This is stock systemd behaviour rather than an AutoVim bug, but
AutoVim is what makes the promise, so it carries the caveat.

**The one-time hardening** (Linux/systemd only — see the note below):

```ini
# ~/.config/systemd/user.conf.d/oom.conf
[Manager]
DefaultOOMPolicy=continue
```

then `systemctl --user daemon-reexec`. An OOM-killed child now dies alone
instead of taking the session with it. The trade-off is stated plainly: this
changes the default for **all** your user units, which is the right call for
interactive sessions and worth a thought if you run services under the same
user manager.

**It covers sessions that are already running.** The natural assumption is "new
panes only", and that is wrong: transient scopes never set `OOMPolicy`
themselves, so systemd resolves it from the manager default at OOM-event time.
Live scopes flip without being recreated — no need to restart your workspaces.

Verify:

```bash
systemctl --user show -p DefaultOOMPolicy                  # -> continue
systemctl --user show <tmux-spawn-*.scope> -p OOMPolicy    # -> continue
```

Two adjacent knobs, if you are still getting killed:

- **Real swap.** zram-only swap gives no true spillover, so a disk swapfile
  buys headroom that compression cannot.
- **`DefaultOOMScoreAdjust=0`** stops tmux/nvim from being *preferred* victims.
  The trade-off is that it redirects kills toward your other applications.

`autovim mem` (above) is the affordance for spotting the pressure before the
kill — it reports RSS per live session, which is usually where the creep shows
up first.

> **macOS:** none of this applies. Transient scopes, `DefaultOOMPolicy` and
> cgroup teardown are systemd mechanisms; Darwin has no equivalent, and the
> tmux session there is not exposed to this failure mode.

## Customizing Without Losing It on Update

AutoVim ships with a **user-owned override layer** at `lua/custom/`,
modeled on NvChad's `custom/` pattern. The directory is gitignored, so
`update.sh` and `git pull` never touch your files. `install.sh`
scaffolds it from `docs/custom-example/` on a fresh install.

Layout:

```
~/.config/nvim/lua/custom/
├── init.lua          ← entrypoint; sourced after stock config
├── options.lua       ← vim.opt.* overrides
├── keymaps.lua       ← keymap overrides / additions
├── autocmds.lua      ← user autocmds
├── plugins/          ← extra / overriding lazy specs (merged by name)
└── utils/            ← helpers; require("custom.utils.foo")
```

Load order — yours runs last for scalars (so `vim.opt.relativenumber = false`
in `custom/options.lua` overrides the stock value); for plugin specs,
lazy.nvim merges yours over the stock by repo name, so
`{ "yongjohnlee80/auto-agents", opts = {...} }` re-uses the stock
plugin entry and overrides only the fields you provide.

See [`docs/custom-example/README.md`](docs/custom-example/README.md)
for the full convention with examples (disabling stock plugins,
overriding their `keys =`, registering new autocmds, etc.).

### Updating

Two paths, same `update.sh` under the hood:

1. **Shell:** `~/.config/nvim/update.sh` directly.
2. **In-editor:** `<leader>aU` (or `:AutoVimUpdate [1-4]`) prompts for
   a playground terminal slot (T1..T4) and runs the script inside
   that floating terminal. You watch the output live; the main nvim
   stays running with its currently-loaded modules. Restart nvim or
   `:Lazy reload` afterwards to pick up new code.

`update.sh` does two things in order against `~/.config/nvim`:

1. **Hard-resets `.git/` to `origin/main`.** `git fetch origin main && git checkout -f -B main origin/main` brings the local branch ref AND the working tree's tracked files to origin's tip in one step. If your checkout still tracks the retired `mac-os` or `omarchy` branch, this is also the **migration**: it moves HEAD onto `main` and says so. A bare `reset --hard` would have repointed the old branch ref at `main`'s content and left you on a branch name that upstream no longer updates — no more silently-lagging `.git/` after upstream rebases. Skipped when `.git/` is absent. **This is destructive against uncommitted edits to tracked files and against any local commits.** Customizations live in `lua/custom/` (gitignored, never touched); commits live in your fork's remote.
2. **Rsyncs the temp clone** onto `~/.config/nvim`. For installs with `.git/` this is a no-op for tracked files (hard reset already produced the same bytes); for raw-tarball / `.git/`-less installs it's the sole update mechanism. `lua/custom/` and every other gitignored path are preserved either way — they're never in the temp clone.

After overlay it runs `Lazy! sync` so the bumped `lazy-lock.json`
pulls fresh plugin versions, then `Lazy! update <family>` so caret
pins advance. Set `AUTOVIM_NO_LAZY_SYNC=1` / `AUTOVIM_NO_FAMILY_UPDATE=1` to skip either.

**Fork users:** the hard reset uses the LOCAL `.git/`'s `origin`
remote (whatever URL it points at), not `$AUTOVIM_REPO`. Point your
`.git/`'s origin at your fork (`git remote set-url origin <fork>`)
so the reset tracks your fork's branch instead of upstream. Any
work you want to keep must already be committed and pushed to that
fork's remote before invoking `update.sh`.

**Upgrade note (one-time, from v0.3.13):** the hard-reset logic
landed in v0.3.14, so the v0.3.13 `update.sh` on disk doesn't have
it. The first `update.sh` run lays the new script down via rsync;
the second run is the v0.3.14 script, which then hard-resets `.git/`
to match origin. After that single bootstrap, future updates are
single-shot.

### Plugin releases at startup

AutoVim's own plugins are the ones a stock spec pins with a caret (`version
= "^0.4.0"`): auto-core, auto-agents, auto-finder, auto-run, AutoDoc, autodb,
worktree and remote-sync. They are updated inside their pins when Neovim
starts, so a new patch release needs no `:Lazy update`:

- **Only the first Neovim checks.** With another Neovim open, nothing is
  checked and nothing changes: every Neovim shares one plugin folder, and
  new files under a running session would mix old code with new. To take a
  release, close them all and start again.
- **Only a session opened on a folder or on nothing** (`nvim`, `nvim .`),
  with a UI. `nvim file`, a commit message and a headless run skip it.
- **It costs about a second at that start:** each plugin's checkout and its
  remote are read at once, and the programs that do the looking (the process
  list and git) have 2.5 seconds between them. Offline, it gives up and says
  nothing.
- **It never crosses a pin.** `^0.4.0` takes `v0.4.x` and never `v0.5.0`.
  The update is lazy.nvim's own (`:Lazy update <names>`), run by a second,
  headless Neovim: a plugin's build step runs, and `lazy-lock.json` gets the
  new commit of each plugin that was updated. That one start waits for the
  build (autodb's is a Go build), three minutes at most, and says on the
  last screen line what it is updating. Ctrl-C stops the update. A plugin
  whose files were not yet changed is tried again at the next start. One
  whose files were, with its build step cut short, is not: the notice names
  it, and `:Lazy build <name>` runs its build.
- **That second Neovim runs nothing of yours.** It is started `--clean`: no
  `init.lua`, no file under `lua/custom/`, no project's own `.lazy.lua`. It
  is given only the plugins being updated, loads none of them, and installs
  nothing that is merely missing.
- **Each plugin is reported by itself:** updated; failed, when a step of its
  update ended in an error (a `make build` that fails, say). A failed one is
  not tried again at the next start: the notice names what to run once the
  cause is put right, `:Lazy build <name>` when its files are the new
  release's already; not updated; or not known, when the update was stopped or left no
  word (a checkout at the new release is not taken for an update on its
  own). An update that never began (the notice says it did nothing) is not
  tried again at the next start either: `:Lazy update <name>` takes the
  release. What the second Neovim printed is kept in `startup-update.log` under
  `:echo stdpath("state")`, in `autovim/`.
- **A Neovim that starts while an update is being installed waits for it**,
  whatever it was opened on, and then loads the plugins the update left.
  The lock is the operating system's own, on a file beside the plugin
  folder, held by whatever is writing: it holds when the Neovim that began
  the update has died, and it is free the moment the writer is gone.
  A small keeper process holds it too, for as long as anything the update
  started in its own process group is still running, whichever Neovim is
  closed or killed meanwhile; the update changes nothing until that keeper
  has said it holds the lock. A program a build step puts in a session of
  its own (a daemon) is outside that, and does not keep later starts
  waiting. Something an update left running in its own group does, for as
  long as it runs: end it. The keeper itself is a Neovim
  (`nvim --headless -l …/startup_update_child.lua keep …`) and ends on an
  ordinary `kill`, which lets the lock go whatever still runs, so that is
  for when you are sure nothing of the update still writes, whether or not
  the Neovim that began the update is still open: an update that ended in
  the middle of a build can leave the build running either way. In a
  container with no init (its first process collects no ended processes,
  as with `sleep infinity` and no `--init`), a Neovim closed in the middle
  of an update leaves its ended update listed for good, and the keeper
  holding the lock for it: every later start waits and then has no
  plugins. Give such a container an init (`docker run --init`), or end the
  keeper once the update's own processes are gone. The keeper does not
  guess from the process list that nothing is left: it cannot be told from
  there. If a second Neovim starts between the check and the update, the
  update is given up for that start.
- **A Neovim that cannot wait it out starts without plugins**, and says so:
  when you press Ctrl-C during the wait, or the wait runs out (three and a
  half minutes) with the update still running, or it cannot tell whether an
  update is running (the lock's file cannot be opened, say). It is a bare
  editor for that one session, rather than one that loaded a folder while it
  was changing. Start it again when the update is done. Once the editor is
  up it says why in full (`:messages`), with the lock's file by name.
  **Do not remove the lock's file** to get past this: an update that is
  running holds its lock through that file, and with the file gone a start
  reads the folder under it. If the reason never passes, see first that you
  may read the file (its owner can make it readable). Then, once no Neovim
  of yours is running at all (`pgrep -a nvim` prints nothing: an update and
  its lock's keeper are Neovims too), start once with
  `AUTOVIM_READ_ON_UNKNOWN_LOCK=1`. That start reads on when it cannot
  tell, says so once it is up, and still waits for a lock it can see is
  held. It cannot see a holder that the failing look hides, so if an update
  is running after all it loads a folder that is changing: it is for that
  one start, not for your shell's profile.
- **What is installed is the release that was chosen**, by its commit. If
  the release's tag is taken away between the look and the install, nothing
  else is installed in its place.
- A plugin is left alone when its spec names a local folder (`dir`, `dev`),
  a `commit` or a `tag`, or has a build step that is a `:command` or a
  function (lazy.nvim loads a plugin to run those). So is any plugin a file
  under `lua/custom/plugins/` mentions, in whatever way (a comment is
  enough): your own spec for a plugin means you look after it. A custom
  spec that puts a plugin's name together at run time is not seen.
- **A fork is never updated, whatever the spec files say.** A checkout whose
  `origin` is not the address the stock spec gives (lazy.nvim's default,
  `https://github.com/<owner>/<name>.git`, or the spec's `url`) is left
  alone: lazy.nvim's update would delete it and clone the stock plugin in
  its place. The same repository under another address (`git@github.com:…`)
  counts as another, as it does to lazy.nvim.

`AUTOVIM_NO_STARTUP_UPDATE=1` in the environment turns it off, and
`:lua =vim.g.autovim_startup_update` shows what the last start did. It needs
a Neovim built with LuaJIT (the usual one), and a file system that gives
file locks: where either is missing no update is made, no start waits, and
that report says why.

### Treesitter parsers after an update

A plugin update changes nvim-treesitter's queries at once and builds its
parsers afterwards, in the background. If Neovim is closed before that ends,
the old parsers stay beside the new queries, and highlighting, or every `:`
in the command line, shows a "Query error". AutoVim looks for this at each
start, builds the parsers that are behind, and says so; restart Neovim once
when it tells you they are built. `update.sh` waits for them.

### Uninstalling

`uninstall.sh` removes AutoVim **and** Neovim. It is deliberately loud about
what it is going to do: it prints an inventory first, then asks about each piece
of user data it found, one at a time. A bare Enter **keeps** the item.

```bash
~/.config/nvim/uninstall.sh              # inventory, then ask about your data
~/.config/nvim/uninstall.sh --dry-run    # inventory only, remove nothing
~/.config/nvim/uninstall.sh --keep-data  # keep every user-data item, no prompts
~/.config/nvim/uninstall.sh --purge      # remove every user-data item, no prompts
~/.config/nvim/uninstall.sh --keep-neovim  # remove AutoVim, keep the Neovim package
```

Start with `--dry-run` if you want to see the blast radius without committing to
anything. Even without it, nothing is touched until you type `yes` at the final
confirmation — `y` is not enough.

Four things it asks about individually, because none of them is AutoVim's to
assume:

| | |
|---|---|
| `.auto-agents-config/` | agent TOMLs, mailboxes, and the knowledge base |
| `lua/custom/` | your own gitignored override layer |
| `~/.config/autovim/` | the workspace registry (`workspaces.tsv`) |
| `~/.local/share/autodb` | database connections, notes, script history |

The knowledge base is a git repo, and uncommitted work in it exists nowhere
else — so its **git status is shown before you decide**, rather than after.

The first two live *inside* `~/.config/nvim`, so choosing to keep them means
they are moved out to a timestamped `~/autovim-rescue-<date>-<time>/` before the
config directory is deleted; the script prints each path as it goes. Choosing to
remove them deletes them with the config. The last two live outside it, so
keeping them simply leaves them alone.

Your project directories, worktrees and git repos are never touched.

## Adding Other Languages

AutoVim ships **Go, Rust, TypeScript, and Python** wired up out of the box, but
it is not locked to them. It's built on [LazyVim](https://www.lazyvim.org/), which
ships **40+ language "extras"** (Rust, C/C++, Java, Ruby, PHP, Elixir, Zig,
Haskell, Kotlin, Scala, Clojure, Vue, Svelte, Astro, Tailwind, JSON, YAML,
TOML, Docker, Terraform, Nix, and more). Enabling one pulls in that language's
**LSP server (auto-installed via Mason), Treesitter parser, formatter, linter,
and DAP adapter** together — so adding a language is normally a one-liner, not a
research project.

The default extras live in [`lazyvim.json`](lazyvim.json):

```json
{
  "extras": [
    "lazyvim.plugins.extras.coding.blink",
    "lazyvim.plugins.extras.lang.python",
    "lazyvim.plugins.extras.lang.typescript",
    "lazyvim.plugins.extras.lang.go"
  ]
}
```

> **Rust is shipped, but not via a LazyVim extra.** Rust support lives in the
> tracked [`lua/plugins/rust.lua`](lua/plugins/rust.lua) overlay and
> `auto-run.nvim`'s `rust` adapter — it wires the config-independent binaries
> (`rust-analyzer`, `codelldb`, `rustfmt`, `clippy`) directly and deliberately
> does **not** import `lazyvim.plugins.extras.lang.rust`, because that extra
> pulls `rustaceanvim`, which owns the rust-analyzer client and DAP outside
> AutoVim's conventions and collides with `auto-run.nvim`'s `<leader>d*` debug
> namespace. See ADR 0194 in the knowledge base for the rationale.

### The update-safe way (recommended) — add it in `lua/custom/`

Because `update.sh` **hard-resets tracked files** (see
[Customizing Without Losing It on Update](#customizing-without-losing-it-on-update)),
`lazyvim.json` is a tracked file — so enabling an extra with the interactive
`:LazyExtras` UI would be **reverted on your next update** unless you commit it
to your own fork. To add a language that *survives updates*, import the extra
from a spec under the gitignored `lua/custom/plugins/` overlay instead:

```lua
-- lua/custom/plugins/lang-zig.lua
return {
  { import = "lazyvim.plugins.extras.lang.zig" },
}
```

Restart nvim (or `:Lazy sync`); Mason installs `zls` (the Zig LSP), the
Treesitter parser, and the formatter automatically. Same pattern for any
`lazyvim.plugins.extras.lang.*` module. (Rust is the exception — it ships
built-in; see the note above.)

### The quick way — `:LazyExtras`

Run `:LazyExtras`, move to the language, press `x` to enable. Fast, but it
**writes to the tracked `lazyvim.json`** — so either commit that change to your
fork, or move the enablement into `lua/custom/` as above, or the next
`update.sh` hard-reset will drop it.

### Languages with no LazyVim extra (or custom tooling)

For a language LazyVim doesn't cover, or to override the tooling for one it
does, add the pieces directly in `lua/custom/plugins/` — the exact pattern the
stock config already uses:

- **LSP server** — merge into `nvim-lspconfig`'s `opts.servers` (see
  [`lua/plugins/gopls.lua`](lua/plugins/gopls.lua) for the merge idiom).
- **Formatter** — register it in `conform.nvim`'s `formatters_by_ft` (see
  [`lua/plugins/formatting.lua`](lua/plugins/formatting.lua)).
- **Linter** — register it in `nvim-lint`'s `linters_by_ft` (see
  [`lua/plugins/lint.lua`](lua/plugins/lint.lua)).
- **Treesitter parser** — add it to `nvim-treesitter`'s `opts.ensure_installed`.
- **Mason binaries** — add the tool names to Mason's `ensure_installed` so
  they install on first launch.

```lua
-- lua/custom/plugins/lang-lua-example.lua  (illustrative shape)
return {
  {
    "neovim/nvim-lspconfig",
    opts = { servers = { my_lsp = { --[[ settings ]] } } },
  },
  {
    "stevearc/conform.nvim",
    opts = { formatters_by_ft = { mylang = { "myfmt" } } },
  },
  {
    "nvim-treesitter/nvim-treesitter",
    opts = { ensure_installed = { "mylang" } },
  },
}
```

Everything under `lua/custom/` is gitignored, so these additions are never
touched by updates. In short: AutoVim *prioritizes* Go/TypeScript/Python, but
any language LazyVim or the wider Neovim ecosystem supports is one small overlay
spec away.

## Platform Behaviour

Everything platform-specific is a runtime check on `main`, not a branch. `lua/utils/platform.lua` is the single place that decides what you are running on; `tests/smoke.lua` asserts both directions of every gate below, so a broken gate fails the suite instead of silently shipping macOS behaviour to Linux.

| Platform | What changes | Where |
|---|---|---|
| **macOS** | `gopls` is taken from your Go toolchain instead of Mason, and a startup warning tells you how to install it if it is missing | `lua/plugins/gopls.lua` |
| **Omarchy** (Arch + Hyprland) | The colorscheme follows Omarchy's system theme, and tracks it live when you switch themes — no restart | `lua/plugins/theme.lua`, `lua/utils/theme_resolve.lua`, and the `OmarchyThemeHotreload` autocmd in `lua/config/autocmds.lua` |
| **Everything else** | Defaults to `catppuccin-mocha` | `lua/utils/theme_resolve.lua` |

### Theme selection

The rule, in one line: **Omarchy follows the system theme; every other platform defaults to `catppuccin-mocha`; on both, a theme you pick yourself wins.**

Picking a theme with `<leader>ut` persists it, so it survives restarts. On Omarchy there is one extra subtlety worth knowing, because Omarchy applies themes *itself*:

- Pick a theme in AutoVim and it overrides the system theme — as you would expect.
- Change the **system** theme afterwards (Hyprland shortcut / `omarchy-theme-set`) and the system wins again, dropping your override. Otherwise a single AutoVim pick would silently disable Omarchy theme switching forever.
- `:AutovimThemeFollowSystem` forgets the override immediately and goes back to whatever the system says.

Internally the saved pick is stamped with the Omarchy theme that was active when you made it; a stamp that no longer matches is what tells AutoVim the system moved on. (This is also why the old `omarchy` branch had *no* theme persistence at all — without the stamp, Omarchy's own theme application is indistinguishable from a user's choice, and the cache pins you to it.)

### Dependency pinning

`lazy-lock.json` is **committed**, so a fresh install gets the exact plugin commits this release was tested with rather than whatever upstream happens to be that day. Regenerate it as part of cutting a release — a caret-pinned plugin with no lock entry is invisible to a lock-driven install, which is how `autodb` and `auto-run.nvim` came to be declared-but-never-installed on a fresh macOS copy. `tests/smoke.lua` section `[12]` now fails on exactly that mismatch.

## Why This Exists

Some people meditate. Some do yoga. I open Neovim, fire up Claude, and write Go and TypeScript until the world makes sense again. This is my happy place -- a terminal where keystrokes are cheap, feedback loops are tight, and the AI pair programmer never judges my variable names.

There's a certain poetry to it: Go for when you want the compiler to hold your hand, TypeScript for when you want the type system to argue with you, and Claude for when you want someone to tell you that your approach is "interesting" before gently suggesting you rewrite the whole thing. Neovim ties it all together like the world's most opinionated glue.

I've tried other setups. I've clicked through menus. I've dragged and dropped. I've used mice like some kind of animal. But nothing beats the flow of modal editing, instant AI assistance, and a config that loads faster than you can say "VS Code is updating." If the terminal is home, this config is the furniture.

## Multi-agent panel

[auto-agents.nvim](https://github.com/yongjohnlee80/auto-agents) replaces the single-agent claudecode panel with a **multi-slot orchestration window**. One right-side window hosts slot 0 (admin) plus a configurable number of agent slots, alongside four floating playground terminals. Every agent — Claude, Codex, Gemini, Copilot, or any shell — lives in its own slot with its own working directory, its own knowledge-base scope, and (optionally) its own diff-review behaviour.

### The slot model

```
                    ┌─────────────────────┐
       editor       │    auto-agents      │
                    │  ┌──────────────┐   │
                    │  │  winbar      │   │
                    │  │  0 1 2 3 4 5 │   │   all slots: one right-side panel
                    │  └──────────────┘   │   (one window, swapped buffers)
                    │  ░░░░░░░░░░░░░░░░   │
                    │  ░  agent term  ░   │
                    │  ░░░░░░░░░░░░░░░░   │
                    └─────────────────────┘

                   T1..T4 : playground floats (F1..F4) — shared shells, not agent slots
```

- **Slot 0 — admin REPL.** A prompt buffer with a tokenizing dispatcher, tab completion, and a help system. This is where wizards run (`agent add`, `project import`, …) and where you read `<verb> ?` docs in a scrollable popup.
- **Slots 1..N — agents.** Configured agents (Claude / Codex / Gemini / Copilot / generic) **all sharing the one right-side panel**, switched by buffer. Empty slots fall back to `$SHELL`.
- **Configurable count.** `N` is `panel.slot_count` — **default 5, adjustable 2–9**. Grow or shrink it live from the admin REPL with `slot add` / `slot remove` (persisted to the TOML). The old slots-6-9 sub-agent *float* tier was retired in the v0.1.24 flat-slot refactor — ephemeral helpers and reviewers are now just extra slots in the same panel.
- **T1..T4 — playground terminals.** A separate set of shared shells (not agent slots) for you and the agents; `term send <N> <text>` is paste-safe so an agent can dispatch a build into T2 without leaving its panel.

### Knowledge base

Since auto-agents v0.3.0, a project's agents share **one KB: the project's primary KB**. You choose it in AutoDoc's kb drawer (`P`, with a confirmation), and auto-core keeps the record. AutoDoc owns everything else about the KB: the v2 layout and scaffold, search, the `KB_OPERATIONS.md` that tells agents how to use it, and `:AutodocKbMigrate` for an older KB. In the admin REPL, `kb` shows the primary KB; it creates nothing.

Each spawn hands the agent the KB's root (also granted with `--add-dir`), its AutoDoc workspace when the primary names one, and its `KB_OPERATIONS.md` when the KB has one. Before the spawn, auto-core refreshes an older, versioned copy of that document to the newest one the installed AutoDoc provided (auto-core v0.3.1, auto-agents v0.3.2 and AutoDoc v0.1.19 or later); a missing, unversioned or newer copy is left as it is. A project with no primary spawns its agents with no KB environment, and they ask you which KB to use.

### Navigation flow

A typical session opens `:AutoAgents` (or `<F5>`) and lands on the admin slot. From there:

- **Direct slot focus.** `<leader>a0`..`a9` jumps to that slot. Inside admin, the same digits work in normal mode (no leader needed).
- **Navigation dock.** `<F12>` opens a small right-edge float listing every slot plus the editor. Press a digit to jump, `e` to return to the editor, anything else to dismiss. Mode-safe — terminal mode doesn't leak into editor buffers. (`<F6>` used to open this too; as of v0.4.10 it opens the [central navigation modal](#navigation-c-g) instead, which reaches the same slots plus everything else.)
- **Help on demand.** `<verb> ?` (e.g. `agent add ?`, `kb ?`) pops a scrollable floating help window. `help open <verb>` opens the underlying markdown if you want to edit it.
- **Wizards.** `agent add`, `agent edit`, `project init` walk you through prompts inside the admin REPL. `<C-c>` aborts at any step. Default for `kind = "claude"`: `diff_review = true` so that agent's edits open in the diff-review queue; additional/helper agents can set `diff_review = false` so their edits stay in their own terminals.

### Diff-review bridge

`diff_review = true` per agent (set during the `agent add` wizard) makes that agent's proposed edits open as a diff split in your editor — left current, right proposed. **You can edit the proposed side manually** before accepting. `:w` accepts, closing the diff rejects. Implemented by injecting `CLAUDE_CODE_SSE_PORT` into the agent's spawn so Claude Code CLI's `openDiff` MCP tool routes through claudecode.nvim. Agents with `diff_review = false` use Claude Code's TUI confirm prompt in their own terminal — useful for sub-agents whose edits you don't want popping at you alongside your main coding agent's.

## What's Inside

- **[LazyVim](https://www.lazyvim.org/)** -- because life's too short to configure everything from scratch, but too long to use someone else's config without tweaking it
- **[auto-agents.nvim](https://github.com/yongjohnlee80/auto-agents)** -- another plugin I wrote: multi-agent orchestration panel. One right-side window holds slot **0** (an admin REPL with a step-by-step wizard) plus a **configurable number of agent slots** (default 5, up to 9, grown/shrunk live with `slot add` / `slot remove`) — all in the same panel, switched by buffer. Plus four playground terminals **T1..T4** mapped to F1..F4. Agents share the project's **primary knowledge base**, chosen in AutoDoc's kb drawer and kept by auto-core; each spawn hands them its root, and its AutoDoc workspace and `KB_OPERATIONS.md` when it has them, the latter brought up to the installed AutoDoc's copy first. TOML-driven config under `<stdpath('config')>/.auto-agents-config/` survives `:cd`. `<F5>` toggles the panel; the admin's wizard creates agents and projects by walking you through prompts. See [Multi-agent panel](#multi-agent-panel) below
- **[auto-finder.nvim](https://github.com/yongjohnlee80/auto-finder)** -- another plugin I wrote: the left-side finder panel and the family's second surface for shared state. Beyond file/mark navigation it hosts a **todo / task-management view** over the `auto-core.todo` store (bucket-grouped open/in-progress/deferred/completed/archived tasks, single-key actions to add/status/assign-to-agent, expandable frontmatter, event-driven refresh) — including a `.todo-list/automated/` **scheduled-task engine** (cron-driven agent tasks) — plus a **dbase section** hosting [autodb](https://github.com/yongjohnlee80/autodb)'s explorer (connections, workspaces, notes and script history, with at-rest encryption and per-user roles owned by autodb's own backend)
- **[claudecode.nvim](https://github.com/coder/claudecode.nvim)** -- soft dependency that auto-agents leans on for the **diff-review bridge**. Per-agent `diff_review = true` in the TOML routes that agent's proposed edits to a diff split in the editor (left current, right proposed; edit the right side, `:w` accepts, close rejects)
- **LSP + Mason** -- language servers managed properly, so Go and TypeScript just work
- **Treesitter** -- syntax highlighting that understands your code, not just your brackets
- **[nvim-dap](https://github.com/mfussenegger/nvim-dap) + [nvim-dap-view](https://github.com/igorlfs/nvim-dap-view) + [nvim-dap-go](https://github.com/leoluz/nvim-dap-go)** -- delve-powered Go debugging with a minimalist inspection panel. Breakpoints, step controls, watches, attach-to-process, and debug-test-under-cursor
- **[worktree.nvim](https://github.com/yongjohnlee80/worktree.nvim)** -- in-editor worktree switcher I wrote. Hops between repos/worktrees under the directory you opened nvim in, with safety rails on add/remove and ghost-buffer cleanup. Comes with a lualine component and optional LSP re-anchor on switch
- **[auto-run.nvim](https://github.com/yongjohnlee80/auto-run.nvim)** -- another plugin I wrote. One run / test / debug surface for Go, Rust and Jest: a config store per repo (`.auto-run/`), test discovery, DAP debugging, and env files applied to every launch. `launch.json` is an import source (`:AutoRun import`, or `I` in the debug pane). auto-finder's tests and debug panes show what will run — active worktree, env file, base, test config — and manage it in place.
- **[autodb](https://github.com/yongjohnlee80/autodb)** -- another project I wrote: a Go database backend that replaced `lazysql` and then `nvim-dbee`. Connections encrypted at rest, `admin`/`editor`/`reader` roles, an audit trail of every executed script (account + IP), IP allowlisting, streaming results, and a refusal to run an `UPDATE`/`DELETE` with no `WHERE`. Driven from `<leader>D*`, with the explorer hosted in auto-finder's **dbase** section — and it runs standalone as a TUI, so the same tool works over SSH
- **[AutoDoc](https://github.com/yongjohnlee80/autodoc)** -- another project I wrote: the knowledge base, over a Go daemon that indexes it (lexical and semantic search, reranking) and runs standalone as a TUI. In AutoVim its kb drawer lives in auto-finder's **kb** section, `<leader>fk` searches the selected KB (the project's primary one by default), and its Markdown preview hosts six coexisting floats on `<leader>m*` — see [Markdown Preview](#markdown-preview). It replaced md-harpoon.nvim and md-render.nvim, and `glow.nvim` before them
- **Floating playground terminals** — four toggleable floats on `F1`–`F4`, owned by [auto-agents.nvim](https://github.com/yongjohnlee80/auto-agents) (the `T1..T4` slots in the [Multi-agent panel](#multi-agent-panel) section). Each has its own persistent shell, marker-based lookup that survives `:cd`, and works from normal *and* terminal mode. `:AutoAgentsTermSend <slot> <text>` (paste-safe) lets agents drive them programmatically
- **Remote sync** ([`yongjohnlee80/remote-sync.nvim`](https://github.com/yongjohnlee80/remote-sync.nvim)) -- a local-first / git-backed workflow for editing files on a shared remote without ever logging Claude or Codex into that remote. Drop a `.autovim-remote.json` at the root of a local mirror; `<leader>Rp` / `<leader>Rd` / `<leader>Rs` / `<leader>RS` / `<leader>Rc` / `<leader>Rl` drive pull / drift-check / push / force-push / configured remote command / log float. Drift detection compares **remote vs git HEAD** (not working tree), so unpushed local edits don't trigger spurious drift. See [Remote Development](#remote-development) for the workflow
- **11 colorschemes** -- because choosing a theme is a form of self-expression (currently rotating through them like outfits)

## Dependencies

`install.sh` installs these as baseline system packages. The rest of this section is what to do if you skipped it (`AUTOVIM_SKIP_DEPS=1`) or are on an unsupported platform:

- **A Go toolchain** — **required**, and installed by `install.sh` on every supported platform. autodb (the database backend, and AutoVim's only SQL surface since v0.4.0) compiles its daemon through a lazy `build` hook that runs `make build`; without `go` on `$PATH` that hook fails and `<leader>D*` reports "no autodb executable found". The Go LSP/debug tooling assumes a toolchain too.
- **`gopls`** — the Go language server. On **macOS** AutoVim deliberately keeps this outside Mason, because new `gopls` releases can briefly outrun Mason's registry / Go proxy cache. If Go is installed but `gopls` is not on `$PATH`, AutoVim shows a startup warning with the install command. Linux keeps using Mason-managed `gopls`.
- **`mise`** — **optional but preferred.** When present it supplies the dev tools on every platform (see [Installation](#installation)); when absent, everything comes from your distro's package manager and nothing else changes.
- **`lazysql`** — **optional, and no longer AutoVim's SQL surface** (autodb is). Only needed if you kept the deprecated `<C-q>` float in your `lua/custom/` layer; the binary then has to be on your `$PATH`.

| Tool | mise (any platform) | Arch | macOS |
|---|---|---|---|
| `go` | `mise use -g go@latest` | `pacman -S go` | `brew install go` |
| `gopls` | — | managed by Mason | `go install golang.org/x/tools/gopls@latest` |
| `lazysql` *(optional)* | — | `yay -S lazysql-bin` (AUR) | `go install github.com/jorgerojas26/lazysql@latest` |

autodb's setup — and what happened to `lazysql` and `nvim-dbee` — is in [SQL Without Leaving Neovim](#sql-without-leaving-neovim).

## Key Bindings Worth Knowing

### Editing & AI agents (auto-agents.nvim)

| Binding | What It Does |
|---|---|
| `jk` | Escape insert mode (the only correct mapping) |
| `<F5>` | Toggle the auto-agents panel (last-focused slot) |
| `<F12>` | Open the auto-agents navigation dock (one-key slot dispatch) |
| `<C-g>` / `<F6>` | **Central navigation modal** — agents / finder / terminals / buffers / views / browser, with user-assignable letters. Works in normal, insert *and* terminal mode. See [Navigation](#navigation-c-g) |
| `<leader>ac` | Toggle the panel |
| `<leader>am` / `<leader>ai` / `<leader>ap` | Bootstrap-refresh a slot: re-ingest doc / re-assert identity / bootstrap mailbox permissions (PERMISSION.md, ADR-0036). Project commands: `:AutoAgentsProject`. |
| `<leader>a0` | Focus admin (slot 0) — the REPL where wizards live |
| `<leader>a1`..`a9` | Focus agent slot N in the right-side panel (active slots run 1..`slot_count`, default 5) |
| `<leader>aU` | `:AutoVimUpdate` — pick T1..T4 and run `update.sh` inside that playground terminal |

Inside the panel:

- The admin REPL has a step-by-step wizard for `agent add`, `agent edit`, `project init`, `project import`. Every step shows `[current]`; press Enter to keep, type to change, **`<C-c>` to cancel**.
- `<verb> ?` (or `<verb> <sub> ?`) opens a scrollable floating help window. `help open <verb>` opens the underlying markdown for hand-editing.

### Run, test & debug (auto-run.nvim)

`<leader>r` launches — lowercase runs, the same letter UPPERCASE debugs. `<leader>d` controls what is running.

| Binding | What It Does |
|---|---|
| `<leader>rt` / `<leader>rT` | Run / debug the test nearest the cursor |
| `<leader>rf` / `<leader>rF` | Run the current test file / choose a test in it to debug |
| `<leader>rp` / `<leader>rP` | Pick an entry point (any config) and run / debug it — a test config runs as a test |
| `<leader>rl` / `<leader>rL` | Again — repeat the last run / debug that actually launched |
| `<leader>rw` | Working directory — a worktree (the `<leader>gw` list), then its root, a project folder or a typed directory. Tests are discovered there and runs / debugs start there; the cwd stays put (also `w` in the debug and tests panes) |
| `F9` | Continue |
| `F8` / `F7` / `F10` | Step over / into / out |
| `<leader>dc` | Continue — resume only; never starts a session |
| `<leader>di` / `<leader>do` / `<leader>dO` | Step into / over / out (no F-keys needed) |
| `<leader>db` / `<leader>dB` / `<leader>dC` | Toggle / conditional / clear-all breakpoints |
| `<leader>dq` / `<leader>dR` | Terminate / restart the session |
| `<leader>dv` / `<leader>dw` / `<leader>de` | dap-view panel / watch expression / evaluate (also visual) |
| `<leader>da` / `<leader>dA` | Go buffers: attach to a local process via delve / to a running `dlv --headless` server |

### Worktree switching

| Binding | What It Does |
|---|---|
| `<leader>gw` | Pick a worktree under the root and `:cd` into it |
| `<leader>gW` | Jump back to the original root directory |

### SQL (autodb)

| Binding | What It Does |
|---|---|
| `<leader>Dc` | Choose a connection |
| `<leader>Dr` / `<leader>DR` | Run the SQL buffer / the visual selection |
| `<leader>Dw` / `<leader>Dn` | Workspace / note picker |
| `<leader>Dh` | Script history |
| `<leader>Dl` | Sign in |
| `<leader>DX` | Maintenance |

`<C-q>` (the old lazysql float) is opt-in via `lua/custom/` — see
[SQL Without Leaving Neovim](#sql-without-leaving-neovim).

### Playground terminals (T1..T4)

Auto-agents brings four shared floating shells — separate from agent slots — keyed to F1..F4. Same key:

| State                          | Effect            |
|--------------------------------|-------------------|
| Slot N has no terminal yet     | Create + focus    |
| Slot N hidden                  | Show + focus      |
| Slot N visible, unfocused      | Move focus to it  |
| Slot N visible, focused        | Hide              |

Moving focus into any non-float window auto-hides every T1..T4 float at once (scoped — won't fight lazygit / lazysql). The T-floats persist across `:cd` (marker-based lookup bypasses snacks's cwd hashing), so an interactive REPL stays alive when you hop worktrees.

Plus `:AutoAgentsTermSend <slot> <text>` (paste-safe via a 60ms-deferred CR) lets agents drive the playground programmatically.

| Binding | What It Does |
|---|---|
| `F1`..`F4` | Auto-agents playground terminal T1..T4 (focus / hide) |
| `F5` | Toggle the auto-agents panel |
| `F6` | Open the central navigation modal (same as `<C-g>`) |
| `F12` | Open the auto-agents navigation dock |

### Markdown

| Binding | What It Does |
|---|---|
| `<leader>ma` / `<leader>ms` / `<leader>md` | Slot left / middle / right — focus if open, reopen with last doc, or render the current buffer (smart fallback for first use) |
| `<leader>mA` / `<leader>mS` / `<leader>mD` | Render the current buffer into slot left / middle / right (replaces what was there) |
| `<leader>mt` | Tab preview (full-screen) |
| `q` / `<Esc>` / `<CR>` (inside a float) | Close that float |

### Remote development (sync-based)

| Binding | What It Does |
|---|---|
| `<leader>Rp` | Pull remote → local mirror (rsync); auto-`git commit` the result as a snapshot. HEAD becomes "current remote state" — the baseline for the next drift comparison |
| `<leader>Rd` | Drift report — compares remote against `git HEAD` (NOT working tree). So unpushed local edits never count as drift; only *the remote* changing since your last sync does |
| `<leader>Rs` | Push local → remote: drift-check (refuses if remote drifted), commit working tree as `snap pre-push`, rsync push, quiet auto-pull. The pre-push commit means HEAD always reflects what was last sent — keeps drift detection honest across sessions |
| `<leader>RS` | **Force push** — bypasses the drift gate. `vim.ui.select` confirms first because the gate exists for a reason (prevents silently overwriting remote changes) |
| `<leader>Rc` | Run a project-configured remote command over ssh. Reads `commands: [{name, cmd}, ...]` from the JSON; multi-entry → picker, single entry → runs directly |
| `<leader>Rl` | Show the last sync's full output in a floating window |
| `<leader>RR` | Register a new project — wizard prompts for host / remote_path / dest_path (default: `cwd/<last-two-of-remote-path joined by ->` lowercased), creates the dir and writes a default `.autovim-remote.json` |
| `<leader>gq` | Pick a remote project (any `.autovim-remote.json` under `~/Source/Remote/` or fallbacks) and `:cd` to it. Pushes the previous cwd onto an in-memory stack |
| `<leader>gQ` | `:cd` back to where you were before the last `<leader>gq` (LIFO; mirrors worktree.nvim's `<leader>gw` / `<leader>gW` pattern within our own keyspace) |

## Run, Test & Debug with auto-run.nvim

The `<leader>r*` and `<leader>d*` bindings are [auto-run.nvim](https://github.com/yongjohnlee80/auto-run.nvim) (it replaced gobugger.nvim). What it runs lives in a per-repo store, `.auto-run/`: configs of kind `run`, `test` and `debug`, each owning its program, args, cwd, build flags, env and env files. `launch.json` is an import source — `:AutoRun import`, or `I` in the debug pane — so a VSCode config comes over once and is edited here after that.

**The panes show what will run.** auto-finder's tests and debug panes open with a state header: the **active worktree** (auto-core's — `w` chooses it, and the cwd never changes), the **env file** applied to every launch (`s`), the **base** launch config merged under every launch (`b`), and in the tests pane the **test config** each runtime resolves to, with why (`c`). The debug pane lists entry points: `o` fans one out, `e` edits a property in place (env values stay masked), `a` adds one, `E` exports it to `launch.json`. The tests pane's Test configs section picks, clears and creates test configs.

**Commands.** Six: `:AutoRun run` / `debug [name]` (a test config runs or debugs as a test), `stop [id]`, `env [select <path> | clear | profile [name|clear]]`, `doctor [--fix | --last-error]`, `import [name]`.

**Failed-start error capture.** When a debug session fails to start (missing binary, build error, bad args), the adapter's output is captured and surfaced as one error with a preview; `:AutoRun doctor --last-error` opens the full output.

**Two attach modes (Go).** `<leader>da` is the PID-picker flow from `nvim-dap-go`: dlv is spawned and attaches to a local process. On Linux with `/proc/sys/kernel/yama/ptrace_scope = 1` this needs `sudo` or relaxed ptrace. `<leader>dA` connects to a dlv that is already running (`dlv attach <pid> --headless --listen=:2345 --accept-multiclient`), prompting for the port — no subprocess, no race.

Typical test-debug flow:

1. Open a test file, drop a breakpoint with `<leader>db`, cursor inside the test.
2. `<leader>rT` — the test's debugger launches with the repo's test config (env, build flags) applied; dap-view opens.
3. `<leader>de` on any expression to evaluate it; `<leader>dw` to watch it across frames. Step with `<leader>di` / `do` / `dO` or the F-keys.
4. `<leader>rL` debugs the same test again. `<leader>dq` terminates.

## Worktree Switching Without Rage

If the directory you opened nvim in contains multiple git repos (or a bare repo with a pile of linked worktrees), `<leader>gw` fans them all out in a picker. Pick one -- nvim's cwd changes, a notification confirms the hop, and you're ready to go. `<leader>gW` takes you home.

Existing `:term` buffers **keep their own pwd**. That's not magic; it's just how POSIX processes work -- each shell inherited nvim's cwd at spawn time and is now an independent process. So your long-running `go test -watch` in terminal A doesn't get yanked around when you jump to a different repo in terminal B.

The picker uses `git worktree list --porcelain` under the hood, so both plain repos and bare-repo layouts with linked worktrees are handled. Bare repos themselves are skipped (you don't cd into those). Branch names show up in brackets; the active cwd gets a `●` marker.

## SQL Without Leaving Neovim

SQL is handled by [**autodb**](https://github.com/yongjohnlee80/autodb) — a Go
backend I wrote to replace the two things that came before it. It is the only
database surface in v0.4.0.

| Binding | What It Does |
|---|---|
| `<leader>Dc` | Choose a connection |
| `<leader>Dr` | Run the current SQL buffer (`<leader>DR` runs the visual selection) |
| `<leader>Dw` | Choose / create a workspace (a group of connections) |
| `<leader>Dn` | Choose / create a note |
| `<leader>Dh` | Script history |
| `<leader>Dl` | Sign in |
| `<leader>DX` | Maintenance |

The auto-finder panel's **dbase section** hosts the explorer, so schemas sit in
the same panel as your files and repos.

**Why a homegrown backend.** autodb owns the parts that matter for touching a
real database from an editor, in one place rather than spread across a UI
plugin: connections encrypted at rest, users with `admin` / `editor` / `reader`
roles, an audit trail of every executed script with the account and IP it came
from, IP allowlisting, streaming results, and a guard that refuses an `UPDATE`
or `DELETE` with no `WHERE` clause. It also runs standalone as a TUI, so the
same tool works over SSH without Neovim.

Connections, users and encryption are autodb's own; nothing lives in AutoVim's
config, and there is no connection file to `chmod 600`. Sign in with
`<leader>Dl` — first run prompts for a root passphrase.

**Retired predecessors.** `lazysql` was the original `<C-q>` float; it had no
native Neovim integration and its own keymap universe. `nvim-dbee` replaced it
in v0.3.10 and was itself **fully removed in v0.4.0** — it was not stable
enough to depend on, and the finder had to carry its own encrypted connection
vault to compensate. Neither is installed any more. If you still want the old
lazysql float, `update.sh` seeds a spec into your user-owned
`lua/custom/plugins/lazysql.lua`; you own it from there, and the binary has to
be on your `$PATH`.

## Navigation (`<C-g>`)

`<C-g>` opens a centred modal that reaches everything in the config. It is the
**primary** navigation surface as of v0.4 — the F-keys below still work, but they
are no longer the only route. F-keys are unreliable across terminal emulators,
tmux and SSH; `<C-g>` is not. `<F6>` opens the same modal for anyone who prefers
a function key.

```
 navigate · my-project        <- the workspace these letters belong to
 1.  agents    (6)      <CR>     go
 2.  finder    (3)      *        bind a letter to the highlighted destination
 3.  terminal  (4)      h / <BS> back up a level
 4.  buffers   (9)      q        close
 5.  views     (3)
 6.  browser   (1)
 d.  dbase                    <- a destination you bound to `d`
```

`views` holds the odds and ends: the diff queue, the auto-core log, and
Neovim's own `:help` — which otherwise lost its one-gesture route when `F1`
went to a playground terminal.

Groups are **discovered, not hard-coded**, so the modal shows what your machine
actually has: your configured agent slots by name, whichever auto-finder
sections you enabled, the four playground terminals, the diff queue / dock /
logs, and the browser. A group with nothing in it is omitted rather than shown
empty — including a **`review`** group that appears once you have opened a repos
diff (`o` on a commit): its one entry, *resume diff review*, reopens that diff on
the same file and line, so leaving it to check a file is a one-gesture round
trip.

### Two keystrokes to anywhere

Highlight a destination, press `*`, give it a letter. It then appears at the
**top level** next to the numbered groups, so a frequent target costs `<C-g>`
then one key — no drilling. Bindings persist in
`stdpath("state")/autovim-nav-binds.json`, keyed by a stable destination id
(`finder.dbase`), so they survive sections being reordered.

**Letters are scoped to the workspace** (`$WORKSPACE`, the same root lazygit and
the Root-Dir pickers use), and the modal's title names it. That is not
cosmetic: which auto-finder sections exist and which agents are configured are
both per-project, so `finder.todos` is a real destination in one project and
nothing at all in the next, and `agents.lector` names an agent another project
has never heard of. Each workspace gets its own set, and the same letter can
mean the right thing in each. An older, unscoped binds file is adopted by the
first workspace you open after upgrading; rebind elsewhere as you go.

`j`/`k` move, `h` backs up, `q` closes — those four letters are reserved and
cannot be bound. `:AutovimNavUnbind <letter>` removes a binding **from the
current workspace**. A binding whose destination no longer exists (a renamed
agent, a disabled section) is hidden rather than shown as a dead row, and kept
on disk rather than silently discarded.

### Browsing the web in a pane

`browser → open in tmux split pane` launches
[terminal-browser](https://github.com/zenbu-labs/terminal-browser) beside
Neovim. The entry only appears when the binary is installed **and** you are
inside tmux, because both are required: terminal-browser paints via the kitty
graphics protocol, and Neovim's built-in terminal (libvterm) neither implements
nor forwards it — so it cannot render *inside* Neovim at all. A sibling tmux pane
is a real terminal talking straight to the host, which is exactly why that works.

## Floating Terminals on F-Keys

> These still work, but `<C-g>` ([Navigation](#navigation-c-g)) is the primary surface now and reaches the same terminals without a function key.

`F1` through `F4` toggle four playground terminals owned by [auto-agents.nvim](https://github.com/yongjohnlee80/auto-agents) (the `T1..T4` slots described in [Multi-agent panel](#multi-agent-panel)). Each is a persistent floating shell — same key from inside hides it, same key from outside brings it back, marker-based lookup that survives `:cd`. F5 is the panel toggle, not a fifth terminal — Codex / Claude / Gemini / etc. live as agent slots **inside** the panel now (configure via `agent add` in the admin REPL).

```
F1 ──> Playground T1
F2 ──> Playground T2
F3 ──> Playground T3
F4 ──> Playground T4
F5 ──> Auto-agents panel toggle
```

**Scripting terminals from outside nvim.** The plugin exposes `require("auto-agents.term").send(slot, cmd)` which injects an arbitrary shell line into a playground terminal's underlying job — useful when a sibling tool (a Claude skill, a shell script, a build wrapper) wants to kick off a long-running command in an already-visible terminal instead of backgrounding it or printing a copy-paste line. The `:TermSend <slot> <cmd>` and `:AutoAgentsTermSend <slot> <text>` user commands wrap the same call.

Any subprocess of an nvim-managed terminal has `$NVIM` set to the parent's RPC socket, so the one-liner is:

```
nvim --server "$NVIM" --remote-expr 'v:lua.require("auto-agents.term").send(1, "make test")'
```

`send` creates the slot if it doesn't exist, brings the window back if it was hidden, and the paste-safe submit (deferred CR) means TUIs read the payload as a paste followed by a single Enter keystroke. The `/run` Claude skill uses this as a third "where to run it" option alongside background (nohup) and copy-paste — set the slot with `--term=<n>` or pick interactively.

## Markdown Preview

[AutoDoc](https://github.com/yongjohnlee80/autodoc)'s preview renders Markdown into separate floating windows; your editing buffer stays untouched (cf. `render-markdown.nvim`, which mutates the buffer in place). Headings, lists and task boxes, box-drawn tables, block quotes and GitHub callouts, fenced code (treesitter-highlighted, with a language label) and the frontmatter header are drawn in the float. A link shows its text, and an image a placeholder with its alt text and path: `gx` on either opens it. A Mermaid block is marked, and `<leader>mb` (or `B` inside a float) opens the document in the browser, rendered by `autodoc --export html`, diagrams drawn. A slot follows its file as it changes on disk.

### Six slots for side-by-side comparison

Six floats coexist, laid out in a 2×3 grid:

```text
<leader>m1 <leader>m2 <leader>m3   ┐
<leader>ma <leader>ms <leader>md   ├── smart "open / focus" — restores cursor
                                   ┘

<leader>m! <leader>m@ <leader>m#   ┐
<leader>mA <leader>mS <leader>mD   ├── shifted: render the current buffer → cursor at top
                                   ┘

<leader>mf ──> Find a markdown file under cwd → pick a panel
<leader>mc ──> Close every float (sources and cursors are kept)
<leader>mb ──> Open in the browser (the focused slot, or the current buffer)
```

The focus keys collapse three behaviors into one keystroke:

1. Float open in that slot → jump cursor into it
2. Float closed but slot has a remembered source → reopen it with the cursor restored to where you left it
3. Slot never used → render the current buffer (so first use just works)

The shifted keys always render the current buffer into the slot, cursor at line 1. `<leader>mf` lists the `*.md` files under cwd through `vim.ui.select` (which Snacks draws in AutoVim) and then asks for a panel. Inside a float, `q` / `<Esc>` dismiss it; the focus key brings it back where you left it.

The commands behind the keys are `:AutodocPreviewFocus`, `:AutodocPreviewRender`, `:AutodocPreviewRenderPath`, `:AutodocPreviewFind`, `:AutodocPreviewCloseAll` and `:AutodocPreviewBrowser`. md-render's full-screen tab preview (`<leader>mt`) has no counterpart and is gone. The browser view needs no `pandoc`: AutoDoc renders the HTML itself.

## Remote Development

A local-first / git-backed sync workflow for editing files on a shared remote *without* logging Claude or Codex into that remote. Nvim runs locally with full AI/LSP, files travel via rsync into a persistent local mirror, and git on the local mirror handles snapshot / drift / merge.

The full architecture and rationale are in [`docs/design-decisions/2026-04-25-remote-dev-local-first-git-backed-sync.md`](docs/design-decisions/2026-04-25-remote-dev-local-first-git-backed-sync.md).

### Setup per project

Drop a `.autovim-remote.json` at the root of the local mirror dir:

```json
{
  "host": "user@vps.team",
  "remote_path": "/srv/mailcow/data/conf",
  "exclude": [".git", "data", "logs", "node_modules"],
  "delete": true,
  "detection": "safe",
  "commands": [
    { "name": "restart", "cmd": "cd /srv/mailcow && docker compose restart postfix-mailcow" }
  ]
}
```

| Field | Required | What it does |
|---|---|---|
| `host` | yes | ssh destination (`user@host` or an alias from `~/.ssh/config`) |
| `remote_path` | yes | Remote directory the local mirror tracks |
| `exclude` | no | rsync `--exclude` list. Defaults exclude local metadata (`.git`, `.autovim-remote.json`, `.env`), build artifacts (`node_modules`, `vendor`, `.direnv`, `target`), OS noise (`.DS_Store`), and cert/key material (`*.pem`, `*.key`, `*.crt`, `*.cert`, `*.p12`, `*.pfx`, plus the `ssl` directory itself — covers the case where mode-700 cert dirs would error rsync's recursive scan). Override per project to expand or replace |
| `delete` | no | Whether `<leader>Rs` passes `--delete-after` (clean mirror). Default `false` (additive push) |
| `detection` | no | One of `"lazy"` / `"safe"` / `"paranoid"` — controls how rsync decides what's changed (per-operation flag bundle). Default `"safe"`. See [Detection modes — fast push, safe pull](#detection-modes--fast-push-safe-pull) below |
| `commands` | no | Array of `{name, cmd}` entries for `<leader>Rc`. Multi-entry → picker; single entry → runs directly. See snippet below |

`commands` example for a service that benefits from more than just "restart":

```json
"commands": [
  { "name": "restart",     "cmd": "cd /home/admin/Docker/forgejo && docker compose restart forgejo" },
  { "name": "stop",        "cmd": "cd /home/admin/Docker/forgejo && docker compose stop" },
  { "name": "logs",        "cmd": "cd /home/admin/Docker/forgejo && docker compose logs --tail=200 forgejo" },
  { "name": "renew-cert",  "cmd": "certbot renew && nginx -t && systemctl reload nginx" }
]
```

Add `.autovim-remote.json` to your local mirror's `.gitignore` if there's anything host-specific in it. Without the file, every `<leader>r*` keymap notifies and no-ops — safe to mash anywhere.

### Recommended workflow (per session)

```
<leader>Rp         pull + auto-snapshot (HEAD = "current remote state")
… edit files locally, no need to git commit between edits …
<leader>Rd         drift check (HEAD vs remote — local edits don't count)
<leader>Rs         push: drift check, auto-snap pre-push, rsync, auto-pull post-push
<leader>RS         FORCE push (confirm prompt; bypasses drift gate)
<leader>Rc         (optional) reload the service on the remote
```

The local mirror is **persistent** — keep the directory and its `.git` around between sessions. Each successful sync (pull or push) advances `HEAD` so it always represents "last synced state in either direction." Deleting `.git/` forfeits drift detection and history.

### How drift detection actually works (the 3-way reference)

Drift is "did the remote change since our last sync?" — NOT "do local files differ from remote files?" The distinction matters because *of course* local files differ from remote when you've been editing them; that's the whole point of the workflow. The drift gate exists to detect a different failure mode: someone else (or some automated process) modified the remote while you were editing locally, and pushing now would silently overwrite their changes.

Three references:

| Reference | What it represents |
|---|---|
| **`git HEAD`** | Last synced state in either direction (auto-snapped after every successful pull or pre-push) |
| **Working tree** | Current local state, including uncommitted edits |
| **Remote** | What's on the VPS right now |

`<leader>Rd` and `<leader>Rs`'s drift check compare **remote vs HEAD**, NOT remote vs working tree. So:

- ✅ Local has unpushed edits, remote unchanged → drift check is clean → push proceeds
- ❌ Remote has changes since last pull, local unchanged → drift detected → push refused, pull-merge required
- ❌ Both edited concurrently → drift detected → conflict, manual resolve via git

`<leader>Rs` also commits a `pre-push` snap before the rsync, so `HEAD` always tracks what was last sent. That's how the model stays coherent across editing sessions: every successful push leaves `HEAD == remote`, and the next drift check uses that as its baseline. The full rationale for comparing against `HEAD` rather than the working tree is in [`docs/design-decisions/2026-04-26-head-based-drift-detection.md`](docs/design-decisions/2026-04-26-head-based-drift-detection.md).

If you genuinely need to push past a drift warning (e.g., you know the remote change is something you want to overwrite — perhaps a leftover state from a prior misconfiguration), use `<leader>RS` (capital). It prompts via `vim.ui.select` to confirm; the friction is intentional.

The first `<leader>Rp` auto-bootstraps a git repo in the local mirror dir (if it isn't already one) and commits the pulled state as the initial snapshot. **The `.autovim-remote.json` is tracked in git on purpose** — it contains no credentials (just host + path + commands), and tracking it means cloning the mirror onto a new laptop instantly restores the workflow with no manual reconstruction. The rsync side still excludes it via the per-project `exclude` list, so the VPS never sees it. Users who want it gitignored anyway can add `.autovim-remote.json` to `.gitignore` by hand. If the mirror dir happens to be *inside* an ancestor git repo (e.g. accidentally dropped under an existing project tree), the snapshot commit is skipped with a warning — `git_state` walks up via `git rev-parse --show-toplevel` to detect this and avoid polluting the parent repo's history.

To bootstrap a new project without typing the JSON by hand: `<leader>RR` opens a three-prompt wizard for host / remote_path / dest_path. The dest_path default is `cwd/<last-two-of-remote-path joined by ->` lowercased — e.g. `/home/admin/Docker/test` → `cwd/docker-test`, `/srv/mailcow/data/conf` → `cwd/data-conf`. The wizard creates the dir and writes a default `.autovim-remote.json`; you `:cd` in and run `<leader>Rp` afterward.

### Detection modes — fast push, safe pull

The `detection` field in `.autovim-remote.json` picks how rsync decides what counts as a change. Three named modes; default is `"safe"`.

#### Philosophy

The three operations have asymmetric risk profiles, and the right detection algorithm differs by operation:

- **Push is intentional.** You just edited something. You *want* the bumped mtime to signal "send this." If push detects too much (false positive), you wasted a few KB of bandwidth — recoverable. Push is fast and re-runnable.
- **Pull is destructive on conflict.** If rsync's stat-based view says "remote file differs" because some container bumped a file's mtime, pull would silently overwrite your unpushed local edits. The cost of a false positive on pull is **lost work** — by far the most expensive failure mode in the workflow.
- **Drift is the gate.** `<leader>Rs` runs a drift check first and refuses to push on any divergence. False positives here block legitimate pushes (forcing pull-then-push or `force=true`); false negatives let you push over a remote update you didn't see.

So push wants speed; pull wants safety; drift wants accuracy. The default mode (`safe`) reflects this: stat-based for push, content-based (`--checksum`) for pull and drift. You can override per-project for either extreme — `lazy` if performance matters more than safety, `paranoid` if you've seen size+mtime equality lie about content.

#### The three modes

| Mode | Push | Pull | Drift | When to use |
|---|---|---|---|---|
| **`lazy`** | stat | stat | stat | All operations trust rsync's default size+mtime detection. Fastest. Vulnerable to phantom mtime drift bumping the gate or silently overwriting on pull. Use when no service is actively writing into the mirror tree (static config snapshots, test fixtures, etc.) |
| **`safe`** *(default)* | stat | **checksum** | **checksum** | Push trusts your intent (fast); pull and drift compare content. The right default for active service mirrors where containers constantly bump dir mtimes |
| **`paranoid`** | checksum | checksum | checksum | Content-compare everywhere, including push. Slowest. Use when size+mtime equality has been observed to lie about content (rare; e.g., generators rewriting files in place with identical metadata) |

#### What each mode actually fixes

The two real-world failure modes the design was built around, and which mode prevents which:

| Mode | Phantom dir-mtime drift blocks `<leader>Rs`? | Phantom file-mtime drift can silently overwrite local edits on `<leader>Rp`? | "Same size+mtime but different content" can be missed? |
|---|---|---|---|
| `lazy` | ✗ Fixed (via universal `-O`) | ⚠️ Risk remains | ⚠️ Risk remains |
| `safe` *(default)* | ✗ Fixed | ✗ Fixed (`--checksum` on pull) | ⚠️ Risk remains on push only (rare) |
| `paranoid` | ✗ Fixed | ✗ Fixed | ✗ Fixed (`--checksum` on push too) |

The dir-mtime fix is mode-independent — `-O` is applied universally, so even `lazy` no longer reports `.d..t...... ./` in drift output. Mode choice is really about *file*-level safety on pull, not the dir-level noise.

#### Universal flags (all modes)

Two flag bundles are correct in *every* mode and not exposed as configuration:

- **`-O` (`--omit-dir-times`)** — kills phantom drift from container-bumped parent-directory mtimes (the symptom that motivated this whole design). Directory mtimes are a side effect of file writes, not an intentional signal.
- **`--no-owner --no-group`** — cross-user pushes can't preserve UID/GID anyway; preserving produces noise + exit-23 warnings.

#### Mental model

> **`lazy` says "I trust the mtimes."**
> **`safe` says "I trust the mtimes locally; I don't trust what the remote did between syncs."**
> **`paranoid` says "I trust nothing; check every byte."**

Most active service mirrors should be `safe`. Most snapshot mirrors (cold storage, test fixtures) can be `lazy`. Almost no one needs `paranoid`.

The full design rationale lives in [`docs/design-decisions/2026-04-26-rsync-detection-modes.md`](docs/design-decisions/2026-04-26-rsync-detection-modes.md).

### When *not* to use this

- For source code on a self-hosted git host, use normal `git push` / `git pull` — rsync is a transport, not a version-control system.
- For huge data dirs (databases, caches, mail spools): rsync round-trips will be slow and the local mirror will balloon. The pattern is intended for service config trees and small source dirs.
- For **disaster recovery**: the local git mirror covers configuration, not application data, secrets, or DB state. It is *not* a backup. Plan DR independently (restic/borg to off-site, scheduled DB dumps, per-service runbooks, tested restores).

## The Stack

```
Neovim + LazyVim
├── Go (the language that says "no" so you don't have to)
├── TypeScript (the language that says "any" when you give up)
└── Claude (the AI that says "have you considered..." before saving your afternoon)
```

## License

[MIT](LICENSE) -- take what you want, blame no one.
