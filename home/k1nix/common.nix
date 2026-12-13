{ ... }:

# NixOS (home/k1nix/default.nix) と macOS (home/k1nix/darwin.nix) で共有する home-manager 設定。
# ここに入れるのは両方で動くものだけ。Linux 専用のもの (デスクトップ、ELF の prebuilt、
# systemd ユーザーサービス、Linux 版 GUI アプリ) は default.nix 側で import する。
# 共有モジュールの中で OS ごとに分けるときは pkgs.stdenv.isLinux / isDarwin を使う。
{
  imports = [
    ./packages.nix
    ./git.nix
    ./zsh.nix
    ./mise.nix
    ./tmux.nix
    ./neovim.nix
    ./gitui.nix
    ./claude-code.nix
    ./herdr-reviewr.nix
    ./linear-tui.nix
  ];

  home.stateVersion = "25.11";

  programs.home-manager.enable = true;
}
