{ lib, pkgs, pkgs-unstable, pkgs-mise, inputs, ... }:

{
  home.packages = (with pkgs; [
    # File / text tools
    eza
    bat
    fd
    fzf
    ripgrep
    jq
    openssl

    # Dev tools
    gitui
    ghq
    peco
    lazygit

    # Image / PDF processing (プロジェクトの check-libs タスクが gm/gs を要求)
    graphicsmagick   # provides `gm`
    ghostscript      # provides `gs`

    # Terminal recording (VHS の .tape から GIF/MP4 を生成。ttyd / ffmpeg は vhs が実行時に要求)
    vhs
    ttyd
    ffmpeg

    # Cloud CLIs (vercel / wrangler は mise 経由で導入。home/k1nix/mise.nix を参照)
    awscli2
    google-cloud-sdk
    terraform        # BSL(unfree)。allowUnfree で許可済み

    # Node (for coc.nvim, ccusage, etc. — mise may also provide it)
    nodejs_22

    # Python
    python3
  ]) ++ lib.optionals pkgs.stdenv.isLinux ((with pkgs; [
    # ---- ここから Linux 専用。macOS では標準の pbcopy / open / Xcode の clang、
    #      GUI アプリは Homebrew 等で入れる前提で、Nix からは入れない。
    # Plasma (X11) セッション用の clipboard ツール。Wayland 側は wl-clipboard を home/k1nix/desktop/cliphist.nix で導入。
    xclip
    xsel
    wl-clipboard

    # macOS-style clipboard shims.
    # WAYLAND_DISPLAY があれば wl-copy/wl-paste、無ければ xsel にフォールバック。
    (writeShellScriptBin "pbcopy" ''
      if [ -n "$WAYLAND_DISPLAY" ]; then
        exec ${wl-clipboard}/bin/wl-copy "$@"
      else
        exec ${xsel}/bin/xsel --clipboard --input "$@"
      fi
    '')
    (writeShellScriptBin "pbpaste" ''
      if [ -n "$WAYLAND_DISPLAY" ]; then
        exec ${wl-clipboard}/bin/wl-paste "$@"
      else
        exec ${xsel}/bin/xsel --clipboard --output "$@"
      fi
    '')

    # macOS-style `open` shim. zsh の shellAliases は対話シェル限定で
    # Neovim の :! やプラグインから呼ばれる非対話シェルでは効かないため、
    # 実バイナリとして PATH に置く。
    (writeShellScriptBin "open" ''
      exec ${xdg-utils}/bin/xdg-open "$@"
    '')

    # Diagram export (drawio の headless export 用に xvfb / chromium を併せて導入)
    drawio           # provides `drawio` CLI (`drawio -x ...`)
    xvfb-run         # headless 用の仮想 X サーバ (`xvfb-run drawio -x ...`)
    chromium

    # Build toolchain (needed by lazy.nvim build steps, e.g. telescope-fzf-native)
    gcc
    gnumake

    # X / utilities
    xdotool

    # Containers (CLI; daemon enabled via modules/docker.nix)
    docker-compose

    # Apps
    obsidian
    ulauncher
    video-trimmer
    sticky           # 付箋アプリ (Linux Mint 製)。色分け・チェックリスト・トレイ常駐
                     # Wayland ではウィンドウ位置を復元できない (X11 の Plasma セッションでは可)
    sticky-notes     # 付箋アプリ (vixalien 製)。GTK4 / libadwaita でネイティブ Wayland。
                     # 実行ファイルは com.vixalien.sticky なので上の sticky とは衝突しない

    # GUI helpers
    kdePackages.kate
  ]) ++ (with pkgs-unstable; [
    # ChatGPT デスクトップアプリ (公式 .deb の再パッケージ, unfree)。Linux 版は
    # 2026-08 にプレビュー公開され、nixpkgs でも unstable のみ x86_64-linux 対応。
    # 同梱 codex は下の pkgs-unstable の codex に差し替えられる。
    chatgpt
  ])) ++ (with pkgs-unstable; [
    # nixos-25.11 の gh は古いため unstable を採用
    gh
  ]) ++ [
    # GPT-6.3 Astra を使うため、未マージの nixpkgs PR (codex 0.177.4) から取得する。
    # 詳細と戻し方は flake.nix の nixpkgs-codex input のコメントを参照。
    (import inputs.nixpkgs-codex { inherit (pkgs.stdenv.hostPlatform) system; }).codex
  ] ++ [
    # herdr (AI エージェント・マルチプレクサ)。nixpkgs 未収録のため公式 flake から取得。
    inputs.herdr.packages.${pkgs.stdenv.hostPlatform.system}.default
  ] ++ [
    # mise は更新が速く nixos-unstable チャンネルでも遅れがちなため、
    # nixpkgs-unstable ブランチ (nixpkgs-mise input) から最新を取得する。
    # nixos-25.11 の mise は [settings] node_compile 未対応でもある。
    #
    # macOS ではソースビルドになり、テスト
    # oci::layer::tests::preserve_metadata_dir_layer_keeps_special_permission_bits が
    # 落ちる (Nix の darwin ビルド環境が setuid ビットを落とすため。mise 2026.6.11 で確認)。
    # 環境由来の失敗なので Mac のときだけ飛ばす。Linux はキャッシュの版をそのまま使う。
    (if pkgs.stdenv.isDarwin then
      pkgs-mise.mise.overrideAttrs (old: {
        checkFlags = (old.checkFlags or [ ]) ++ [
          "--skip=oci::layer::tests::preserve_metadata_dir_layer_keeps_special_permission_bits"
        ];
      })
    else
      pkgs-mise.mise)
  ];
}
