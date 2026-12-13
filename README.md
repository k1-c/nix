# nix

k1-c's NixOS / macOS (nix-darwin) configuration (flake). Manages multiple machines from a single flake.

![flake check](https://github.com/k1-c/nix/actions/workflows/check.yml/badge.svg)

## Layout

```
.
├── flake.nix              # flake entry / nixosConfigurations / darwinConfigurations
├── hosts/                 # per-machine config
│   ├── daiv/              #   main desktop (NVIDIA RTX 5070 Ti, Windows dual boot, tries aide changes)
│   ├── insomnia/          #   sub desktop (NVIDIA + Intel NPU)
│   ├── dwarf/             #   AI assistant host (Intel iGPU, runs aide)
│   ├── mind/              #   sub desktop (Intel iGPU + DisplayLink)
│   └── mbp/               #   MacBook Pro M1 (nix-darwin)
├── modules/               # NixOS modules (shared across hosts)
│   ├── aide/              #   aide agent base: Hermes, user hermes, LAN block (dwarf + daiv)
│   └── desktop/           #   SDDM + COSMIC (default) / Plasma / Hyprland
└── home/k1nix/            # home-manager
    ├── common.nix         #   shared by NixOS and macOS (shell, git, nvim, tmux, CLIs)
    ├── default.nix        #   NixOS: common + Linux-only (user "k1nix")
    ├── darwin.nix         #   macOS: common only (user "k1nix", same as NixOS)
    ├── claude-code.nix    #   Claude Code + statusLine (repo / branch / Linear issue)
    └── desktop/           #   waybar / fuzzel / hyprlock etc.
```

## Hosts

| host     | CPU/GPU                              | role         |
| -------- | ------------------------------------ | ------------ |
| daiv     | i9-13900KF + NVIDIA RTX 5070 Ti      | main desktop |
| insomnia | Intel + NVIDIA RTX 3070              | sub desktop  |
| dwarf    | Intel + iGPU                         | AI assistant (aide) |
| mind     | Intel + iGPU (DisplayLink dock)      | sub desktop  |
| mbp      | Apple M1 (MacBookPro17,1), macOS     | laptop (nix-darwin) |

`daiv` notes: Intel VMD is enabled on this board (keep `vmd` in the initrd; do **not** disable VMD in BIOS or the Windows install on the other NVMe stops booting). Windows lives on a separate ESP, so it is picked from the firmware boot menu; see `hosts/daiv/default.nix` for the optional systemd-boot entry.

The NixOS hosts share a single user account `k1nix`. Initial password is `password` (see below).

## Desktop environments

Pick at login via SDDM:

- **COSMIC** (Wayland) — default on every host. Uses COSMIC 1.10 from `nixos-unstable` (see `modules/desktop/cosmic.nix`) for Frosted Glass. Untested on the NVIDIA hosts as of 2026-09; if it fails to start, pick Plasma from SDDM.
- **Plasma** (Wayland) — Liquid Glass-ish look (KWin Blur + Background Contrast + `kde-rounded-corners`, transparent panel). Walker bound to `Meta+Return` / `Meta+D`. Animated wallpaper via `plasma-smart-video-wallpaper-reborn` (drop a file at `~/.config/wallpaper/animated.mp4`).
- **Hyprland** (Wayland, dynamic tiling)

Per-DE home-manager configs live in `home/k1nix/desktop/{plasma,hyprland}.nix`. KDE side is configured declaratively via `plasma-manager`. waybar and friends run as systemd user units bound to `graphical-session.target`.

> SDDM greeter itself still runs on X11 (`wayland.enable = false`) to dodge the NVIDIA + open-module + `kwin_wayland` atomic-modeset bug — only the Plasma *session* is Wayland.

## Focus mode

Blocks every site in Google Chrome except an allowlist, via a root-owned Chrome policy (`URLBlocklist ["*"]` + `URLAllowlist`), so it cannot be switched off from the browser UI. See `modules/focus-mode/`.

```sh
focus on [90m]       # start (no password); extends if already on
focus off            # turns off 10 minutes later (sudo); `focus cancel` to undo
focus allow <URL>    # add a host to this machine's allowlist (sudo)
focus / focus list   # status / effective allowlist
```

The allowlist is a minimal template in `modules/focus-mode/allowlist.txt` (browser internals, localhost, search, Google sign-in) plus a per-host file `/etc/focus-mode/allowlist.txt` that is not in git. Keep anything work-related in the per-host file — this repo is public. Edit it with `focus allow` or `sudoedit`.

## X block

`x.com` / `twitter.com` are always blocked via `/etc/hosts`, in every browser. See `modules/networking/`.

```sh
x-allow [10m]        # unblock for a while (sudo); blocked again when the time is up
x-allow off          # block again now (no password)
x-allow status       # status / time left
```

A rebuild or reboot also blocks it again.

---

## Initial setup (fresh machine)

Assumes you have booted the NixOS minimal ISO.

### 1. Partition & mount

```sh
# UEFI layout (GPT + ESP)
sudo parted /dev/nvme0n1 -- mklabel gpt
sudo parted /dev/nvme0n1 -- mkpart ESP fat32 1MiB 512MiB
sudo parted /dev/nvme0n1 -- set 1 esp on
sudo parted /dev/nvme0n1 -- mkpart primary 512MiB 100%

sudo mkfs.fat -F 32 -n boot /dev/nvme0n1p1
sudo mkfs.ext4 -L nixos /dev/nvme0n1p2

sudo mount /dev/disk/by-label/nixos /mnt
sudo mkdir -p /mnt/boot
sudo mount -o umask=077 /dev/disk/by-label/boot /mnt/boot
```

### 2. Clone & generate hardware config

```sh
nix-shell -p git --run 'git clone https://github.com/k1-c/nix /mnt/etc/nixos'
cd /mnt/etc/nixos

# Create a directory for the new host (example: laptop)
mkdir -p hosts/laptop
sudo nixos-generate-config --root /mnt --show-hardware-config \
  > hosts/laptop/hardware-configuration.nix
```

### 3. Add the host definition

Copy `hosts/dwarf/default.nix` as a starting point for `hosts/laptop/default.nix`, then:

- set `networking.hostName` to `laptop`
- if the machine has NVIDIA, import a `./nvidia.nix` modeled after `hosts/insomnia/nvidia.nix`

Add one line to `nixosConfigurations` in `flake.nix`:

```nix
laptop = mkHost "laptop" "x86_64-linux";
```

### 4. Install

```sh
sudo nixos-install --flake /mnt/etc/nixos#laptop
# After reboot, log in as k1nix / password
```

---

## Install directly from GitHub (no clone)

When the target host is already defined in this flake (`insomnia` or `dwarf`) and the
disk layout matches what is committed in `hosts/<name>/hardware-configuration.nix`,
you can skip the clone step and let `nixos-install` fetch everything over the network.

```sh
# Boot the NixOS minimal ISO, then partition & mount /mnt
# (see "Initial setup" step 1)

# Install straight from the GitHub flake
sudo nixos-install \
  --flake github:k1-c/nix#dwarf \
  --no-root-password   # the user already has initialPassword
```

Notes:

- Older ISOs may not have flakes enabled by default. Add `--option experimental-features 'nix-command flakes'` if `nixos-install` complains about unknown experimental features.
- For a brand-new machine without a matching `hosts/<name>/` directory, this shortcut does not work. Use the full "Initial setup" flow to clone, generate `hardware-configuration.nix`, add the host to `flake.nix`, push, and then install.
- Pinning to a specific revision: `github:k1-c/nix/<commit-or-tag>#dwarf`.

---

## Applying to an existing machine (insomnia / dwarf)

```sh
git clone https://github.com/k1-c/nix ~/dev/git/github.com/k1-c/nix
cd ~/dev/git/github.com/k1-c/nix

# Evaluate first to catch errors safely
sudo nixos-rebuild dry-build --flake .#$(hostname)

# Apply
sudo nixos-rebuild switch --flake .#$(hostname)
```

> `nix flake` only sees git-tracked files. When trying local changes, at least `git add -A` (no commit needed) before running `nixos-rebuild`.

---

## macOS (mbp)

nix-darwin + home-manager. Only `home/k1nix/common.nix` is used; desktop / Linux-only apps are not.
GUI apps stay with Homebrew (not managed by Nix yet).

Requires **macOS 14 Sonoma or newer** (nixpkgs 25.11's minimum). Upgrade macOS first.

```sh
# 1. Install Nix (official multi-user installer). If you use the Determinate installer,
#    pass --prefer-upstream-nix, or nix-darwin and Determinate Nix will fight over nix.conf.
sh <(curl -L https://nixos.org/nix/install)

# 2. Clone (needs a new shell so nix is on PATH)
git clone https://github.com/k1-c/nix ~/dev/git/github.com/k1-c/nix
cd ~/dev/git/github.com/k1-c/nix

# 3. First switch (darwin-rebuild is not installed yet)
sudo nix --extra-experimental-features 'nix-command flakes' \
  run nix-darwin/nix-darwin-25.11#darwin-rebuild -- switch --flake .#mbp

# Later
sudo darwin-rebuild switch --flake .#mbp
```

- The first switch refuses to overwrite existing `/etc/zshrc`, `/etc/bashrc`, `/etc/nix/nix.conf`. Rename them to `*.before-nix-darwin` as the error says, then rerun.
- home-manager refuses to overwrite existing dotfiles (`~/.zshrc`, `~/.config/nvim/init.lua`, `~/.claude/statusline.sh`, …). Move them aside, or set `home-manager.backupFileExtension`.
- Homebrew stays in PATH; Nix-managed commands come first.

---

## Updating

```sh
# Refresh flake.lock
nix flake update

# Update a single input
nix flake update nixpkgs

# Apply
sudo nixos-rebuild switch --flake .#$(hostname)
```

To roll back a generation:

```sh
sudo nixos-rebuild switch --rollback
# Or pick an older generation from the GRUB menu
```

---

## Git: per-directory GitHub accounts

`home/k1nix/git.nix` only holds the personal identity. Work identities stay out of this public repo and live in untracked files under `~`, selected by where ghq clones the repo (`~/dev/git/github.com/<owner>/<repo>`).

- **Base config (tracked).** HTTPS credentials come from gh, pinned to the personal account with `gh auth token --user k1-c`. `gh auth git-credential` is not used, because it always answers with gh's *active* account, whichever one `gh auth switch` last picked.
- **`~/.gitconfig.local` (untracked).** The base config includes it. It maps an owner directory to a per-account file:

  ```gitconfig
  [includeIf "gitdir:~/dev/git/github.com/<org>/"]
  	path = ~/.gitconfig.<org>
  ```

- **`~/.gitconfig.<org>` (untracked).** Overrides the identity and the credential helper:

  ```gitconfig
  [user]
  	name = <name>
  	email = <work-email>

  # The empty value clears the inherited (personal) helper; without it git
  # would still try the personal token first.
  [credential "https://github.com"]
  	helper =
  	helper = "!f() { test \"$1\" = get || exit 0; echo username=<work-account>; echo \"password=$(gh auth token --hostname github.com --user <work-account>)\"; }; f"
  ```

To add an account, run `gh auth login` for it (both accounts stay logged in; `gh auth status` lists them), then add an `includeIf` + file pair. Check it from inside a clone:

```sh
git config --show-origin --get-all user.email
git config --show-origin --get-all credential.https://github.com.helper
```

Caveats:

- `includeIf "gitdir:..."` only matches inside an existing repo. Before the first clone, `ghq get` uses the base (personal) credentials. For a private work repo the personal account cannot read, force the include for the clone:

  ```sh
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=include.path GIT_CONFIG_VALUE_0=~/.gitconfig.<org> \
    ghq get <org>/<repo>
  ```
- This only switches **git**. The `gh` CLI itself (`gh pr create`, …) still uses the active account, so run `gh auth switch` or set `GH_TOKEN` when working on those repos.

---

## Security note

`hosts/{insomnia,dwarf}/default.nix` ships with a hardcoded `initialPassword = "password"`.

- While this repository is public, the password is visible to anyone
- After the first install, log in, run `passwd` to change it, then delete that line and commit
- Long-term, migrate to secret management with `sops-nix` or `agenix`

`initialPassword` is only written when `/etc/shadow` has no entry for the user, so once `passwd` has changed it the option becomes a no-op. Still, the literal stays in git history, so it is hygienic to strip it.

---

## CI

GitHub Actions runs `nix flake check --no-build` on every push / PR / `workflow_dispatch` (`.github/workflows/check.yml`). `nix flake check` skips `darwinConfigurations`, so a separate macOS job evaluates `darwinConfigurations.mbp` (eval only).

What it catches:

- Nix syntax errors
- References to nonexistent attributes / options
- Typos in import paths
- `flake.lock` consistency

What it does **not** catch: actual builds (proprietary NVIDIA and friends are not fetched in CI). Run `nixos-rebuild dry-build` locally, or extend the workflow with a build job if needed.

---

## Flake inputs

| input              | source                                     | purpose                                     |
| ------------------ | ------------------------------------------ | ------------------------------------------- |
| `nixpkgs`          | `NixOS/nixpkgs/nixos-25.11`                | main package set                            |
| `nixpkgs-unstable` | `NixOS/nixpkgs/nixos-unstable`             | a few newer packages (gh, codex)            |
| `home-manager`     | `nix-community/home-manager/release-25.11` | user-level configuration                    |
| `nix-darwin`       | `nix-darwin/nix-darwin/nix-darwin-25.11`   | macOS system configuration (mbp)            |
| `plasma-manager`   | `nix-community/plasma-manager`             | declarative KDE Plasma 6 home-manager module |
