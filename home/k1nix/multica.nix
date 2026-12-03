{ pkgs, lib, ... }:

# Multica (https://multica.ai) — 人と AI コーディングエージェントが同じタスクボードで
# 働くサービス。デスクトップアプリと CLI を入れる。どちらも nixpkgs 未収録。
#
# 配布物 (どちらも GitHub Release multica-ai/multica):
#   - multica-desktop: AppImage を appimageTools.wrapType2 で包む。中身は Electron 44 の
#     アプリで、デーモン用の `multica` CLI (静的リンクの Go バイナリ) を
#     resources/app.asar.unpacked/resources/bin に同梱している。アプリはこの同梱 CLI を
#     最優先で使い、PATH 上の multica は最後の候補なので、下の CLI を入れても
#     アプリの動きは変わらない。起動時にログインシェルの PATH を復元 (fix-path) してから
#     claude / codex などのエージェント CLI を探すので、PATH 周りの追加設定は要らない。
#   - multica: ターミナルで使う CLI (`multica issue ...` や手動のデーモン)。
#     静的リンクの Go バイナリなので展開して置くだけでよい。
#
# 自動更新はどちらも働かない (更新は下記の手順で行う):
#   - アプリ内の更新 (electron-updater) は環境変数 APPIMAGE が無いと止まる作りで、
#     wrapType2 では APPIMAGE が設定されない。
#   - CLI のデーモンは GitHub の新しいリリースを見つけると自分自身を置き換えようとするが、
#     Nix ストアは書けないので、ラッパーで MULTICA_DAEMON_AUTO_UPDATE=false を既定にして止める。
#
# 更新手順:
#   - 最新版: gh release list -R multica-ai/multica --limit 1
#   - 下記 version を書き換え、desktopHash / cliHash をそれぞれ
#       gh release view v<ver> -R multica-ai/multica --json assets \
#         -q '.assets[] | select(.name == "<アセット名>") | .digest'
#     で得た sha256 を
#       nix hash convert --hash-algo sha256 --to sri <hex>
#     で SRI 形式にして書き換える。アセット名は
#     multica-desktop-<ver>-linux-x86_64.AppImage と multica-cli-<ver>-linux-amd64.tar.gz。
let
  version = "0.14.0";
  desktopHash = "sha256-7ze6tLYNcF6hdMy2PYIjSMCQyowDjQUr7OEzWDh5LLY=";
  cliHash = "sha256-g3RAVo0LUCIO9gZHqEFVRok85tdeD67ebTqb5a7jYXA=";

  releaseUrl = "https://github.com/multica-ai/multica/releases/download/v${version}";

  meta = {
    homepage = "https://multica.ai";
    # Apache-2.0 に独自の追加条件を付けた "Multica License" (source-available)
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };

  multica-desktop =
    let
      pname = "multica-desktop";
      src = pkgs.fetchurl {
        url = "${releaseUrl}/multica-desktop-${version}-linux-x86_64.AppImage";
        hash = desktopHash;
      };
      appimageContents = pkgs.appimageTools.extract { inherit pname version src; };
    in
    pkgs.appimageTools.wrapType2 {
      inherit pname version src;

      nativeBuildInputs = [ pkgs.makeWrapper ];

      # - .desktop の Exec は AppImage 用 (AppRun --no-sandbox) なので、ラッパーに差し替える。
      #   MimeType の x-scheme-handler/multica はブラウザでのログイン後に戻ってくるのに使う。
      # - Electron 44 は Wayland を自動で選ぶが、fcitx5 で日本語入力するには
      #   --enable-wayland-ime が要る。nixpkgs の Electron アプリと同じく
      #   NIXOS_OZONE_WL (modules/desktop/common.nix で設定) があるときだけ付ける。
      extraInstallCommands = ''
        install -Dm444 ${appimageContents}/${pname}.desktop -t $out/share/applications
        substituteInPlace $out/share/applications/${pname}.desktop \
          --replace-fail 'Exec=AppRun --no-sandbox %U' 'Exec=${pname} %U'
        cp -r ${appimageContents}/usr/share/icons $out/share

        wrapProgram $out/bin/${pname} \
          --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-wayland-ime=true}}"
      '';

      meta = meta // {
        description = "Desktop client for Multica, a task board shared by people and AI coding agents";
        mainProgram = pname;
      };
    };

  multica-cli = pkgs.stdenv.mkDerivation {
    pname = "multica-cli";
    inherit version;

    src = pkgs.fetchurl {
      url = "${releaseUrl}/multica-cli-${version}-linux-amd64.tar.gz";
      hash = cliHash;
    };

    # tarball の直下に multica / LICENSE / README* が並んでいる (トップディレクトリ無し)
    sourceRoot = ".";

    nativeBuildInputs = [ pkgs.makeWrapper pkgs.installShellFiles ];

    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall

      install -Dm755 multica $out/libexec/multica/multica
      makeWrapper $out/libexec/multica/multica $out/bin/multica \
        --set-default MULTICA_DAEMON_AUTO_UPDATE false

      runHook postInstall
    '';

    # cobra の completion サブコマンドで補完を生成する (HOME はビルド中は書けない場所なので逃がす)
    postInstall = ''
      export HOME=$TMPDIR
      installShellCompletion --cmd multica \
        --bash <($out/libexec/multica/multica completion bash) \
        --zsh <($out/libexec/multica/multica completion zsh) \
        --fish <($out/libexec/multica/multica completion fish)
    '';

    meta = meta // {
      description = "Command-line client and agent daemon for Multica";
      mainProgram = "multica";
    };
  };
in
{
  home.packages = [ multica-desktop multica-cli ];
}
