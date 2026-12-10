# Caleb's Spacemacs configuration

The `mathematiguy` branch of my Spacemacs fork carries my personal config in this folder:

| File | What it is |
|---|---|
| `init.el` | My dotfile (what normally lives at `~/.spacemacs`). `~/.spacemacs` is a symlink to it. |
| `claude-cluster.el` | Claude Code / Slurm helpers for the Mila cluster (sessions, nodes, terminals, squeue). |

## Setting up a new machine (e.g. ngahere)

```sh
# 1. Clone my fork, on this branch
git clone -b mathematiguy git@github.com:mathematiguy/spacemacs.git ~/.emacs.d
cd ~/.emacs.d
git remote add upstream https://github.com/syl20bnr/spacemacs

# 2. Point ~/.spacemacs at the config in the repo
[ -e ~/.spacemacs ] && mv ~/.spacemacs ~/.spacemacs.old
ln -s ~/.emacs.d/caleb/init.el ~/.spacemacs

# 3. Start Emacs; Spacemacs installs the packages on first launch
```

Prerequisites on the machine:

- **vterm** needs `cmake`, `libtool` / `libtool-bin` and a C compiler to build its module.
- **Fonts:** EB Garamond (org headings / variable-pitch text).
- **Cluster commands** (`SPC a C …`) need a `mila` host in `~/.ssh/config` using
  ControlMaster (so the 2FA login is reused), and the `cn-*` /
  `*.server.mila.quebec` entries for compute nodes.
- **pdf-tools:** run `M-x pdf-tools-install` once to build `epdfinfo`.

## Day to day

```sh
cd ~/.emacs.d
git pull                       # get changes made on the other machine
git add caleb && git commit -m "…" && git push
```

Pull Spacemacs updates occasionally:

```sh
git fetch upstream
git merge upstream/develop     # conflicts are unlikely: this branch only adds caleb/
git push
```

## Key bindings added (`SPC a C …`)

| Key | Command |
|---|---|
| `c` `b` `r` `p` `f` `q` `k` `m` | claude-code: start, switch, send region, prompt file, insert file path, quit, close, menu |
| `n` | New Claude session: this PC, an ssh host, or a cluster node |
| `l` | List all Claude sessions and jump to one |
| `K` / `x` | Kill a cluster Claude session / scancel a holder job |
| `d` | Dired on the session directory via the login node |
| `s` | Start a cluster node (CPU/GPU presets) and open a shell on it |
| `t` | Terminal on this PC, an ssh host (ngahere) or a cluster node |
| `j` | `*squeue*` buffer: auto-refresh every 2s, running jobs first; `g` `d` `t` `q` |

Other changes in `init.el`:

- Mouse wheel scrolls Claude Code's fullscreen view (sends SGR wheel reports to vterm).
- `C-x C-<letter>` goes to Claude in Claude buffers (except `C-x C-c`, `C-x C-f`).
- `pdf-loader-install` so PDFs open in pdf-view-mode without `pdf-tools-install`.
- `slurm-mode` installed for its `#SBATCH` script helpers.
- TRAMP tuned for the cluster's OTP prompt and ssh ControlMaster reuse.
