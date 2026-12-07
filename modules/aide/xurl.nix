# xurl: X (Twitter) API の公式 CLI (https://github.com/xdevplatform/xurl)。
# aide は Hermes の同梱スキル xurl から X を使う。nixpkgs に無いのでここでビルドする。
#
# xurl はログイン (OAuth 2.0) で求めるスコープを決め打ちにしていて、DM の読み書きと
# メールアドレスも含む。aide には要らないので、この 3 つを外してからビルドする
# (k1-c/aide の docs/decisions/0013)。
{ lib, buildGoModule, fetchFromGitHub }:

buildGoModule rec {
  pname = "xurl";
  version = "1.3.4";

  src = fetchFromGitHub {
    owner = "xdevplatform";
    repo = "xurl";
    rev = "v${version}";
    hash = "sha256-N7I+qgdsLtHd30PiEc39iY9jjJd2LuRpVH5UUF8LH1A=";
  };

  vendorHash = "sha256-3yUZZYHcDpCaK55uiVw4X9mxvda9iL+XwPpSXheKOSc=";

  postPatch = ''
    sed -i -e '/"dm\.read",/d' -e '/"dm\.write",/d' -e '/"users\.email",/d' auth/auth.go
    # 上流が書き方を変えて外れなかったら、ビルドを止める
    if grep -nE '"(dm\.read|dm\.write|users\.email)"' auth/auth.go; then
      echo "xurl: スコープを外せなかった" >&2
      exit 1
    fi
  '';

  # xurl chat (XChat) は cgo と非公開のライブラリが要る。使わないので、上流の配布物と同じく無効でビルドする
  env.CGO_ENABLED = 0;

  ldflags = [
    "-s"
    "-w"
    "-X github.com/xdevplatform/xurl/version.Version=${version}"
  ];

  # このテストは版を埋め込まないビルド (User-Agent が xurl/dev) を前提にしている
  checkFlags = [ "-skip=^TestBuildRequest$" ];

  meta = {
    description = "Official CLI for the X API (without DM and email scopes)";
    homepage = "https://github.com/xdevplatform/xurl";
    license = lib.licenses.mit;
    mainProgram = "xurl";
  };
}
