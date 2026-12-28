# herdr-setup

Install [herdr](https://herdr.dev) with its agent skill, agent integrations, plugins, shortcuts and [graphify](https://github.com/Graphify-Labs/graphify) in one line.

## 1. Before you start

1. Install `git`. You do not need to sign in to GitHub.
2. Install the coding agents you use, then sign in to each one:

| Agent | Sign in |
| --- | --- |
| Claude Code | `claude auth login` |
| Codex | `codex login` |
| Antigravity CLI | run `agy` and follow the prompts |

Run each agent once before the installer. An integration can only be installed after the agent has created its config directory.
Agents are optional: any that are missing are skipped. If you add one later, run the installer again.

## 2. Install

Clone the repository first.

```sh
git clone https://github.com/sunghwanism/herdr-setup.git
cd herdr-setup
```

Then run the installer from the clone.

macOS / Linux (including WSL)

```sh
./install.sh
```

Windows (PowerShell)

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

You can run the installer again at any time; plugins and shortcuts you already have are skipped.
Plugins are installed without a confirmation prompt (`--yes`), and each one runs the build script from its own repository.

## What gets installed

- **herdr**: the latest stable version, from the official installer, only if it is missing. An existing herdr is left as is.
- **herdr skill**: in `~/.agents/skills/herdr` and `~/.claude/skills/herdr`.
- **Claude Code multi-agent rule**: [claude-multi-agent.md](config/claude-multi-agent.md) is appended to `~/.claude/CLAUDE.md`, if `claude` is installed. Inside herdr, Claude then starts agents in split panes when you ask for multiple agents. An existing file is backed up, and the rule is not added twice. It applies to every project; delete the section to turn it off.
- **Agent integrations**: for Claude Code, Codex and Antigravity CLI, if they are installed. They add a hook to the agent's config so herdr can restore its conversations and name tabs after them.
- **graphify**: turns a folder of code and documents into a knowledge graph. The `graphifyy` package (double y) is installed with `uv tool install`, only if `graphify` is missing; if `uv` is missing, its official installer runs first. The `/graphify` skill (`$graphify` in Codex) is then added to your user directory for Claude Code, Codex and Antigravity CLI, if they are installed. For Claude Code, graphify also adds a short section to `~/.claude/CLAUDE.md`; an existing file is backed up first. Running the installer again refreshes the skill. To update graphify itself, run `uv tool upgrade graphifyy`.
- **Plugins**: listed in [config/plugins.txt](config/plugins.txt).

| Plugin | macOS / Linux | Windows |
| --- | --- | --- |
| annotate | Yes | Yes |
| herdr-board | Yes (built with Rust) | Not supported |
| herdr-file-viewer | Yes | Yes |
| herdr-sidebar | Yes | Yes |
| herdr.auto-title | Yes | Yes |
| persiyanov.reviewr | Yes | Yes |

- **Shortcuts**: listed in [keys.unix.toml](config/keys.unix.toml) for macOS / Linux and [keys.windows.toml](config/keys.windows.toml) for Windows.

| Key (`prefix` is `ctrl+b`) | Action |
| --- | --- |
| `prefix+f` / `prefix+shift+f` | Open the file viewer in a split / tab |
| `prefix+d` / `prefix+alt+d` | Choose a directory and open it in a split / tab (macOS / Linux only) |
| `prefix+y` | Toggle reviewr |
| `prefix+a` | Annotate the selection |
| `prefix+ctrl+v` | Paste annotations into the agent's prompt, then archive them |
| `prefix+m` | Manage annotations |
| `prefix+shift+a` | Copy all annotations |
| `prefix+ctrl+a` | Copy all annotations, then archive them |
| `prefix+ctrl+s` | Send all annotations to the agent immediately, then archive them |
| `prefix+ctrl+p` | Sidebar quick open |
| `prefix+shift+k` | Open herdr-board (macOS / Linux only) |

If you already have a `config.toml`, the installer backs it up and adds only the shortcuts whose keys are free. Keys you already use are not changed.

## Add an SSH machine

The installer does not register machines. To add one, first check that `ssh` reaches it, then run this in a terminal:

```sh
ssh you@host
herdr machine add you@host --label "Build machine"
```

`you@host` can also be a host name from your SSH config. If herdr is missing on the remote machine, it asks before installing it there.
The machine then appears in the herdr sidebar.

## Rust

Building herdr-board needs Rust and a C compiler. If `cargo` is missing, the installer uses rustup to install Rust in `~/.cargo`.
To avoid that, run the command below. Without `cargo`, only herdr-board is skipped, and the installer exits with code 1.

```sh
HERDR_SETUP_NO_RUST=1 ./install.sh
```

## Customize

Edit the files in `config/`, then run `./install.sh` or `.\install.ps1` again. The installer uses the local files in your clone.
