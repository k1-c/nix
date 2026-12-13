{ pkgs, ... }:

# macOS ホスト (nix-darwin) 用。NixOS 用は ./default.nix。
# ユーザー名は NixOS と同じ k1nix。違うのはホームのパス (/Users) だけ。
{
  imports = [
    ./common.nix
  ];

  home.username = "k1nix";
  home.homeDirectory = "/Users/k1nix";

  programs.zsh.envExtra = ''
    # 元の ~/.zshenv (rustup が書いた 1 行) を引き継ぐ。~/.zshenv は home-manager が持つ。
    [ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

    # Homebrew と ~/.local/bin は Nix より後ろに足す。先頭に置くと Homebrew の gh / nvim や
    # ~/.local/bin の claude / mise (公式インストーラ版) が Nix の版を隠してしまう。
    path+=(/opt/homebrew/bin /opt/homebrew/sbin "$HOME/.local/bin")
  '';

  home.packages = with pkgs; [
    # ~/.claude/statusline.sh は GNU の sha256sum と `date -d` を使う。
    # macOS 標準の BSD 版には無いので、GNU coreutils を PATH の先頭側に置く。
    coreutils
  ];
}
