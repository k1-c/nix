{ ... }:

# NixOS ホスト用。macOS 用は ./darwin.nix。
{
  imports = [
    ./common.nix

    # Linux 専用 (ELF の prebuilt / AppImage / systemd ユーザーサービス / Linux 版 GUI)
    ./prisma.nix
    ./vscode.nix
    ./antigravity.nix
    ./antigravity-cli.nix
    ./composio.nix
    ./terminal-browser.nix
    ./multica.nix
    ./optio.nix
    ./desktop
  ];

  home.username = "k1nix";
  home.homeDirectory = "/home/k1nix";
}
