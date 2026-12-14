{ pkgs, pkgs-unstable, ... }:

# mbp — MacBook Pro 13" (M1, 2020 / MacBookPro17,1)。nix-darwin で管理する macOS ホスト。
#
# 前提:
#   - nixpkgs 25.11 は macOS 14 Sonoma 以上が前提。Monterey (12) のままでは
#     キャッシュのバイナリが起動しないものがあるので、先に macOS を上げておく。
#   - Nix は公式インストーラ (または Determinate の --prefer-upstream-nix) で入れる。
#     Determinate Nix は自分で nix.conf を管理するので、使うなら nix.enable = false にする。
#
# 適用:
#   sudo darwin-rebuild switch --flake ~/dev/git/github.com/k1-c/nix#mbp
#   (初回は darwin-rebuild が無いので README の手順で nix run する)
{
  imports = [
    ../../modules/nix-settings.nix
  ];

  nixpkgs.hostPlatform = "aarch64-darwin";

  # macOS が初期設定時に付けた名前 (「<氏名>のMacBook Pro」) を使わず、他のホストと同じく
  # ホスト名で揃える。localHostName (Bonjour の <name>.local) は hostName から決まる。
  networking.hostName = "mbp";
  networking.computerName = "mbp";

  # flake から入れたいユーザー (sudo なしで substituter を足す等) を信頼する。
  nix.settings.trusted-users = [ "@admin" ];

  # nix-darwin 25.05 以降、ユーザー単位の設定 (defaults, homebrew 等) の適用先。
  system.primaryUser = "k1nix";

  # home-manager (useUserPackages) がホームを知るために必要。
  users.users.k1nix.home = "/Users/k1nix";

  # /etc/zshrc に Nix の PATH を流し込む。ログインシェルは zsh (chsh -s /bin/zsh)。
  # fish は使わない (Homebrew の fish は /etc/fish を読まないので PATH も通らない)。
  programs.zsh.enable = true;

  # 1Password。NixOS (modules/programs.nix) と同じく版の新しい unstable を使う。
  # nix-darwin のモジュールは、アプリを /Applications/1Password.app へ rsync し、
  # CLI を /usr/local/bin/op へコピーする。アプリとの連携 (生体認証でのアンロック) は
  # op がこの場所にあるときだけ動く。アプリは読み取り専用で置かれるので自己更新はせず、
  # 更新は flake の nixpkgs-unstable を上げて rebuild する。
  programs._1password = {
    enable = true;
    package = pkgs-unstable._1password-cli;
  };
  programs._1password-gui = {
    enable = true;
    package = pkgs-unstable._1password-gui;
  };

  # sudo を Touch ID で通す (/etc/pam.d/sudo_local。OS アップデートでも消えない)。
  security.pam.services.sudo_local.touchIdAuth = true;

  # nix-darwin の互換性バージョン。初回インストール時の値から変えない。
  system.stateVersion = 6;
}
