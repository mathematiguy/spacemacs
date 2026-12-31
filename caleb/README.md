# Caleb's Spacemacs configuration

The `mathematiguy` branch of my Spacemacs fork carries my personal config in this folder:

| File | What it is |
|---|---|
| `init.el` | My dotfile (what normally lives at `~/.spacemacs`). `~/.spacemacs` is a symlink to it. |
| `claude-cluster.el` | Claude Code / Slurm helpers for the Mila and Lynx clusters (sessions, nodes, terminals, squeue). |
| `latex-word-count.el` | In LaTeX buffers, `M-=` and `SPC x c` count the words as printed, with the source count beside it. |
| `zotero.el` | `SPC a z` searches the Zotero library in Helm: open PDFs, cite, copy entries to a paper's `.bib`. |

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
- **Cluster commands** (`SPC a C …`) need, in `~/.ssh/config`, a login host per
  cluster using ControlMaster (so the 2FA login is reused) plus entries for its
  compute nodes: `mila` with `cn-*` / `*.server.mila.quebec`, and `lynx` with
  `lca????` / `lg?????` / `*.lynx.stacc.site`.  Clusters, their node names
  and sbatch presets are listed in `claude-cluster-clusters`; commands that
  need a cluster ask which (defaulting to the one you're logged in to).

  The Lynx entries (put them above any `Host *` block):

  ```
  # Lynx
  Host lynx lynx?                      # Login node aliases
      Hostname      %h.stacc.site
  Host lca???? lg?????                 # Compute node aliases
      Hostname %h.lynx.stacc.site
  Match host    *.lynx.stacc.site      # Compute node settings
      ProxyJump   lynx
  Match host         *.stacc.site      # All-node settings
      User                     caleb.moses
      IdentityFile             ~/.ssh/id_ed25519
      Port                     22
      PreferredAuthentications publickey,keyboard-interactive
      ServerAliveInterval      60
      ServerAliveCountMax      3
      # Reuse one authenticated connection (Emacs checks it with ssh -O check)
      ControlMaster            auto
      ControlPath              ~/.cache/ssh/%r@%h:%p
      ControlPersist           yes
  ```

  `~/.cache/ssh` must exist (`mkdir -p ~/.cache/ssh`), and the first
  `ssh lynx` from a terminal accepts the host key.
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

## Zotero (`SPC a z`)

Lists the whole Zotero library; type to filter by author, title, year or keyword. `RET` opens the PDF, `TAB` lists the
other actions (cite, copy the entry to this paper's `.bib`, web page, show in Zotero, notes in `~/org/papers`), and
`C-SPC` marks several papers. Needs Zotero with the Better BibTeX plugin. The library is exported again when it has
changed (`SPC u SPC a z` forces it); with Zotero closed, the last export is used.

## Key bindings added (`SPC a C …`)

| Key | Command |
|---|---|
| `c` `b` `r` `p` `f` `q` `k` `m` | claude-code: start, switch, send region, prompt file, insert file path, quit, close, menu |
| `n` | New Claude session: here (the current buffer's machine and directory, the default), this PC, an ssh host, or a cluster node |
| `N` | Same as `n`, but always starts another session with a fresh conversation |
| `l` | List all Claude sessions and jump to one |
| `K` / `x` | Kill a cluster Claude session / scancel a holder job |
| `d` | Dired on the session directory via the login node |
| `s` | Start a cluster node (CPU/GPU presets) and open a shell on it |
| `t` | Terminal on this PC, an ssh host (ngahere) or a node on either cluster |
| `T` | Same as `t`, but always opens another terminal (also `C-u` before `t`) |
| `j` | `*squeue CLUSTER*` buffer: auto-refresh every 2s, running jobs first. `n`/`p` (`j`/`k`) move between jobs, `RET` job details, `o`/`e` follow the output/error log live, `f` open the log file, `t` shell on the node, `d` scancel, `g`, `q` |

Other changes in `init.el`:

- Mouse wheel scrolls Claude Code's fullscreen view (sends SGR wheel reports to vterm).
- `C-x C-<letter>` goes to Claude in Claude buffers (except `C-x C-c`, `C-x C-f`).
- `pdf-loader-install` so PDFs open in pdf-view-mode without `pdf-tools-install`.
- `slurm-mode` installed for its `#SBATCH` script helpers.
- TRAMP tuned for the cluster's OTP prompt and ssh ControlMaster reuse.
