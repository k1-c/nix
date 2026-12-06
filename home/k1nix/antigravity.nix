{ pkgs, pkgs-unstable, lib, ... }:

# Antigravity App — Google の AI エージェント用デスクトップアプリ (起動コマンドは `antigravity`)。
# Gemini 4 Neon を GUI で使うために入れる。ターミナル用の `agy` は ./antigravity-cli.nix。
#
# 背景:
#   - Gemini 4 Neon は 2026-11-18 に出た Google のモデル。Google AI Pro / Ultra の
#     有料プランなら Antigravity (App / CLI / IDE 拡張) で使える。Free と Plus では使えない。
#     Neon を使えるプランでは新しい会話の既定のモデルになる。
#     https://antigravity.google/blog/gemini-4-neon-in-google-antigravity/
#   - nixpkgs での名前は `antigravity-hub`。`antigravity-ide` は VS Code 派生の別製品なので間違えない。
#   - nixpkgs-unstable の pin は 2.32.1 で古い。Neon が出た後の修正を取り込むため、
#     ここで最新版に差し替える。パッケージの作り方は 2.32.1 から変わっていないので
#     version と src の差し替えだけで済む。
#   - nixpkgs のラッパーは Wayland では --ozone-platform-hint=auto を付けるが、
#     fcitx5 で日本語入力するのに要る --enable-wayland-ime は付けない (./multica.nix と同じ事情)。
#     ここで足す。
#
# 運用:
#   - bump 時は version / buildId / hash を更新する。
#     最新版と buildId:
#       curl -fsSL https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/manifest/latest-x64-linux.yml
#       # files[].url が .../antigravity-hub/<version>-<buildId>/linux-x64/... になっている
#     hash:
#       nix store prefetch-file --json --hash-type sha256 <下の url> | jq -r .hash
#   - アプリ内の自動更新は効かない (Nix ストアは書けない)。更新は上記の手順で行う。
#
# 使い方:
#   antigravity    # 初回は Google アカウントでサインインする (ブラウザが開く)
#   会話の入力欄の下にあるモデル選択で Gemini 4 Neon を選び、思考の深さ (Low / Medium / High / Extra) を選ぶ。
#   Neon が出てこないときは、サインインし直してから新しい会話で試す。
let
  version = "2.38.0";
  buildId = "4725664708952064";

  sources = {
    "x86_64-linux" = {
      platform = "linux-x64";
      hash = "sha256-fkq2mx5QdPr0OOxmkWvFoezjQFRH/h04FbIOve5P4Hs=";
    };
    "aarch64-linux" = {
      platform = "linux-arm";
      hash = "sha256-1uGUuN0jeQP0T1chIZNZ1ate9VdnecbdkDhpqn2bqfY=";
    };
  };

  src = sources.${pkgs.stdenv.hostPlatform.system} or
    (throw "antigravity: unsupported platform ${pkgs.stdenv.hostPlatform.system}");

  antigravity = pkgs-unstable.antigravity-hub.overrideAttrs (old: {
    inherit version;
    src = pkgs.fetchurl {
      url = "https://storage.googleapis.com/antigravity-public/antigravity-hub/${version}-${buildId}/${src.platform}/Antigravity.tar.gz";
      inherit (src) hash;
    };
    passthru = old.passthru // { inherit buildId; };

    postFixup =
      let
        from = "--enable-features=WaylandWindowDecorations";
      in
      assert lib.assertMsg (lib.hasInfix from old.postFixup)
        "antigravity: nixpkgs の postFixup が変わった。--enable-wayland-ime の付け方を見直す";
      lib.replaceStrings [ from ] [ "${from} --enable-wayland-ime=true" ] old.postFixup;
  });
in
{
  home.packages = [ antigravity ];
}
