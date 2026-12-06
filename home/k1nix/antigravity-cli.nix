{ pkgs, pkgs-unstable, ... }:

# Antigravity CLI (`agy`) — Gemini 4 Neon / Argon をターミナルから使うための Google 公式 CLI。
# GUI のデスクトップアプリは ./antigravity.nix。
#
# 背景:
#   - Gemini CLI (`gemini`) は 2026-06-18 に個人向け (無料 / Google AI Pro / Ultra) の
#     提供が終了し、Antigravity CLI に置き換わった。Gemini CLI 自体は残っているが
#     Google は「Gemini 4 Argon には最適化していない。Argon は Antigravity を使え」
#     としている (https://geminicli.com/)。
#   - Gemini 4 Argon は 2026-10-15 から Google AI Pro (無料トライアル除く) でも
#     Antigravity (デスクトップ / CLI) で使える。Argon 専用の週次クォータが別枠で付く。
#   - Gemini 4 Neon は 2026-11-18 から Google AI Pro / Ultra の有料プランで使える
#     (Free と Plus では使えない)。Neon を使えるプランでは既定のモデルになる。
#   - nixpkgs は `antigravity-cli` として収録済みだが、nixpkgs-unstable の pin は
#     1.5.13 で古い (Orchestrator の実行役を `/model` で選ぶには 1.5.14 以降が要る)。
#     ここで最新版に差し替える。pin より古い版を書いたままにすると nixpkgs の版を
#     下げることになるので、nixpkgs-unstable を上げたときは版を比べる。
#
# 運用:
#   - bump 時は version / buildId / hash を更新。
#     最新版:  curl -fsSL https://storage.googleapis.com/antigravity-public/antigravity-cli/latest
#     buildId: curl -fsSL https://storage.googleapis.com/antigravity-public/antigravity-cli/<ver>/manifest.json \
#                | jq -r '.platforms."linux-x64".url'   # .../<ver>-<buildId>/linux-x64/...
#     hash:    nix store prefetch-file --json --hash-type sha256 <url> | jq -r .hash
#   - `agy` は自身をバックグラウンドで自動更新しようとするが、store は書けないので
#     効かない。更新は上記の手順で行う。
#
# 使い方:
#   agy            # 初回は Google サインイン (ブラウザが開く)。資格情報は Secret Service に保存
#   agy models     # 契約プランで使えるモデル一覧
#   /model         # セッション内でモデル切替。選択は次回以降も保持される
#   agy --model gemini-4-neon-xhigh   # Neon を思考の深さ xhigh で (--effort xhigh でも指定できる)
#   agy --model gemini-4-argon
#   設定: ~/.gemini/antigravity-cli/settings.json、MCP: ~/.gemini/config/mcp_config.json
let
  version = "1.5.26";
  buildId = "6705709862223872";

  sources = {
    "x86_64-linux" = {
      path = "linux-x64/cli_linux_x64.tar.gz";
      hash = "sha256-bvfJRH6dfr5YRmgVXzU7S6HYQ3PUFPAF7Ug7Jbgyogs=";
    };
    "aarch64-linux" = {
      path = "linux-arm/cli_linux_arm64.tar.gz";
      hash = "sha256-1CnYY6XrRKUHmTOy/iUFL02Mj04RJy3F7uYCeN9u2Q8=";
    };
  };

  src = sources.${pkgs.stdenv.hostPlatform.system} or
    (throw "antigravity-cli: unsupported platform ${pkgs.stdenv.hostPlatform.system}");

  antigravity-cli = pkgs-unstable.antigravity-cli.overrideAttrs (old: {
    inherit version;
    src = pkgs.fetchurl {
      url = "https://storage.googleapis.com/antigravity-public/antigravity-cli/${version}-${buildId}/${src.path}";
      inherit (src) hash;
    };
  });
in
{
  home.packages = [ antigravity-cli ];
}
