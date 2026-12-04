{ pkgs, pkgs-unstable, ... }:

# Optio (コーディングエージェントのオーケストレーター) の CLI をソースから作って導入する。
# Optio Local のデーモン (`optio local up`) もこの CLI で動かし、systemd のユーザーサービスで常駐させる。
#
# 背景:
#   - CLI (`@optio/cli`) は npm に公開されていない。公式もリポジトリからのビルドを案内している。
#   - CLI はつなぐ Optio のサーバーと同じ版にする。サーバーの版を上げたら、ここの version も上げる。
#   - Optio は Node.js 26 と pnpm 10 を要求する。nixos-25.11 には Node.js 26 が無いので、
#     どちらも nixpkgs-unstable から取る。
#
# 運用:
#   - bump 時は version を変え、src と pnpmDeps の hash を "" にして rebuild し、
#     エラーに出る hash に置き換える (src が先に失敗するので 2 回)。
#     最新タグ: gh release list -R jonwiggins/optio --limit 5
#   - nixpkgs-unstable の bump で fetchPnpmDeps の出力の形式 (fetcherVersion) が変わったら、
#     pnpmDeps の hash を作り直す。
#
# 仕組み:
#   - pnpm のワークスペースのうち `@optio/cli` とその依存だけを入れ、tsup で dist/optio.js を作る。
#   - dist は `ws`・`node-pty` などを node_modules から読む。node_modules ごと $out/lib/optio に置き、
#     $out/bin/optio は Node.js 26 で dist/optio.js を起動するラッパーにする。
#   - pnpmConfigHook は install scripts を走らせないので、node-pty のネイティブモジュールは
#     buildPhase で node-gyp から作る。ヘッダーは npm_config_nodedir で Nix の Node.js から取る。
#
# デーモン (optio-local.service):
#   - Optio の画面で「My machine」を選んだ作業を、このマシンの claude / codex で動かす。
#     エージェントは $SHELL のログインシェルで起動されるので、PATH などは普段のシェルと同じになる。
#   - `optio login` を済ませたマシンでだけ動く (ConditionPathExists)。ログインしたあとは
#     `systemctl --user start optio-local` で起動する。ログは `journalctl --user -u optio-local`。
#   - gh のトークンをキーリングから読み、SSH の鍵を gcr のエージェントから使うので、
#     デスクトップにログインしてから起動する (graphical-session.target)。
#   - サービスが止まる・再起動すると、このマシンで動いている作業も止まる。
let
  version = "0.26.10";

  nodejs = pkgs-unstable.nodejs_26;
  pnpm = pkgs-unstable.pnpm_10.override { inherit nodejs; };

  optio = pkgs-unstable.stdenv.mkDerivation (finalAttrs: {
    pname = "optio-cli";
    inherit version;

    src = pkgs-unstable.fetchFromGitHub {
      owner = "jonwiggins";
      repo = "optio";
      tag = "v${version}";
      hash = "sha256-JOYMHk2Ju8XmrjdWaOQ+cEcEU/Zp4A+JtVhzgdpIT3c=";
    };

    pnpmWorkspaces = [ "@optio/cli..." ];

    pnpmDeps = pkgs-unstable.fetchPnpmDeps {
      inherit (finalAttrs) pname version src pnpmWorkspaces;
      inherit pnpm;
      fetcherVersion = 5;
      hash = "sha256-sZjlQqyUnop7ZKv0h/bnkw1K2gKvWD+bdEOUApMAzdc=";
    };

    nativeBuildInputs = [
      nodejs
      pnpm
      pkgs-unstable.pnpmConfigHook
      pkgs-unstable.python3
      pkgs-unstable.makeWrapper
    ];

    env.npm_config_nodedir = nodejs;

    buildPhase = ''
      runHook preBuild
      pnpm --filter @optio/cli rebuild node-pty
      pnpm --filter @optio/cli build
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/optio/apps $out/lib/optio/packages
      cp -r node_modules $out/lib/optio/
      cp -r apps/cli $out/lib/optio/apps/
      # dist に取り込み済みだが、node_modules のリンク先として要る
      cp -r packages/shared $out/lib/optio/packages/
      makeWrapper ${nodejs}/bin/node $out/bin/optio \
        --add-flags $out/lib/optio/apps/cli/dist/optio.js
      runHook postInstall
    '';
  });

  # エージェントは PR を gh で作る。gh は既定で active なアカウントを使うので、
  # git の認証 (git.nix) の既定と同じアカウントのトークンを GH_TOKEN で渡す
  optio-local-up = pkgs.writeShellScript "optio-local-up" ''
    token=$(${pkgs.gh}/bin/gh auth token --hostname github.com --user k1-c) || exit 1
    export GH_TOKEN="$token"
    exec ${optio}/bin/optio local up
  '';
in
{
  home.packages = [ optio ];

  systemd.user.services.optio-local = {
    Unit = {
      Description = "Optio Local daemon";
      ConditionPathExists = "%h/.config/optio/credentials.json";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${optio-local-up}";
      Restart = "on-failure";
      RestartSec = 30;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
