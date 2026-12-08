# aide (k1-c のパーソナル AI アシスタント) のエージェントを動かす土台。
# aide を常時動かすホストの共通部分 (./host.nix) が import する。
#
# ここが持つのは: Hermes Agent 本体とエージェントが使うコマンド、実行ユーザー hermes、
# hermes から自宅 LAN への通信の遮断。
# 常駐サービスと Tailscale Serve は ./host.nix、自動更新は dwarf だけが持つ (hosts/dwarf/aide.nix)。
# daiv では、作業コピーの aide を k1-c/aide の scripts/install-local.sh で入れる。
# 設計の背景は k1-c/aide の docs/decisions/0005-host-on-dwarf.md、0007-verify-on-daiv.md、0016。
{ config, lib, pkgs, pkgs-unstable, inputs, ... }:

let
  cfg = config.aide;
  user = "hermes";

  # Hermes の venv の Python を、名前 name のコマンドとして置く。同梱スキル (google-workspace など) は
  # スクリプトを PATH の python で動かすが、Hermes の Nix パッケージは Python を PATH に出さない。
  # venv の bin には hermes なども入っているので、bin ごとは PATH に入れない
  hermesPython = name: pkgs.writeShellScriptBin name ''
    exec ${cfg.package.passthru.hermesVenv}/bin/python3 "$@"
  '';

  home = config.users.users.${user}.home;

  # hermes の git の設定。aide が k1-c と同じように開発 (コミット・PR・マージ) するため、
  # k1nix の git の設定 (home/k1nix/git.nix) のうち、エージェントにも要るものだけを写す。
  # エイリアス・エディタ・ghq・ディレクトリごとのアカウントの切り替えは人の手作業用なので写さない。
  # GitHub の認証は gh (k1-c のアカウントでログインしたもの) に任せる。gh は PATH から引く
  # (gh auth setup-git は Nix ストアの絶対パスを書くので、gh を更新すると壊れる)。
  # aide-wiki はリポジトリ側で user.name = aide にしているので、そちらが優先される
  ghHelper = [ "" "!gh auth git-credential" ];
  gitConfig = pkgs.writeText "hermes-gitconfig" (lib.generators.toGitINI {
    user = {
      name = "k1-c";
      email = "shun.kimura@integritis.io";
    };
    credential = {
      "https://github.com".helper = ghHelper;
      "https://gist.github.com".helper = ghHelper;
    };
    apply.whitespace = "fix";
    branch.sort = "-committerdate";
    init.defaultBranch = "main";
    push.default = "current";
  });
  gitIgnore = pkgs.writeText "hermes-gitignore" ''
    **/.claude/settings.local.json
  '';

  # hermes から届かないようにする宛先
  blocked4 = [ "10.0.0.0/8" "172.16.0.0/12" "192.168.0.0/16" "169.254.0.0/16" ]
    ++ lib.optional cfg.blockTailnet "100.64.0.0/10";
  # IPv6 の Tailnet (fd7a:115c:a1e0::/48) は fc00::/7 に含まれるので、どのホストでも止まる
  blocked6 = [ "fc00::/7" "fe80::/10" ];

  # hermes ユーザー (aide とそのブラウザ・シェル) から自宅 LAN への通信を止める。
  # Tailscale の ACL は Tailnet の中しか守らないため。名前解決 (53) だけは通す
  # (DNS はルーターか MagicDNS が返す)。
  # 先頭の 2 行は、読み込み直すときに古いテーブルを消すための定型。
  egressRules = pkgs.writeText "aide-egress.nft" ''
    table inet aide_egress
    delete table inet aide_egress
    table inet aide_egress {
      set lan4 {
        type ipv4_addr
        flags interval
        elements = { ${lib.concatStringsSep ", " blocked4} }
      }
      set lan6 {
        type ipv6_addr
        flags interval
        elements = { ${lib.concatStringsSep ", " blocked6} }
      }
      chain output {
        type filter hook output priority filter; policy accept;
        meta skuid != "${user}" accept
        udp dport 53 accept
        tcp dport 53 accept
        ip daddr @lan4 counter reject
        ip6 daddr @lan6 counter reject
      }
    }
  '';
in
{
  options.aide = {
    package = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      # 上流の Nix パッケージは、版を渡さないと 0.0.0 としてビルドされる。すると Hermes の版の
      # 下限を持つプラグイン (aide が Claude のサブスクで動くために使う claude-subscription-directsdk
      # など) を入れられない。flake.nix の hermes-agent の tag と同じ版にする
      default = inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
        version = "0.23.6";
      };
      description = "Hermes Agent 本体 (flake input の hermes-agent)。";
    };

    # Hermes の Nix パッケージは Chromium を同梱しないので nixpkgs のものを置く
    # (Hermes は PATH 上の chromium を使う)。nodejs は npx で起動する MCP サーバーのため。
    # Claude Code は、aide が Claude をサブスク (Pro/Max) の利用枠で使うためのもの。Hermes の
    # プラグインが公式の CLI を通して動かす (k1-c/aide の docs/decisions/0008)。k1nix の
    # Claude Code と同じ flake input で、CI が毎日上げる。python / python3 は Hermes の Python
    # (上の hermesPython)。Google のライブラリなど、同梱スキルのスクリプトが使うものが入っている。
    # xurl は、同梱スキル xurl が X を使うための CLI (./xurl.nix)。
    # gh は、aide が k1-c のアカウントで PR の作成・マージをするため (k1nix と同じく unstable)
    agentPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      readOnly = true;
      default = [
        cfg.package
        pkgs.git
        pkgs.openssh
        pkgs.nodejs
        pkgs.chromium
        inputs.nix-claude-code.packages.${pkgs.stdenv.hostPlatform.system}.default
        (hermesPython "python")
        (hermesPython "python3")
        (pkgs.callPackage ./xurl.nix { })
        pkgs-unstable.gh
      ];
      description = "エージェントが使うコマンド。hermes ユーザーと常駐サービスの PATH に入れる。";
    };

    blockTailnet = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        hermes から Tailnet の他の端末 (100.64.0.0/10) への通信も止める。
        ホストの Tailscale は人の端末として Tailnet に入るので、Tailscale の ACL では hermes を
        止められない。aide 専用のノード (./host.nix) は userspace モードなので、hermes はそちらを
        通って Tailnet に出ることはできない。
      '';
    };
  };

  config = {
    # 名前解決で IPv4 のアドレスを先に返す (glibc の既定の表から ::ffff:0:0/96 だけを 10 から 100 に上げる)。
    # 自宅 LAN はルーターが IPv6 のアドレスと経路を配るが、外へ届かないことがある。ブラウザは IPv4 に
    # 切り替えるが、Python (Hermes のスキルが使う Google のライブラリなど) は IPv6 を先に試して
    # タイムアウトまで待たされる。IPv6 が通っていても、順番が変わるだけ
    networking.getaddrinfo.precedence = {
      "::1/128" = 50;
      "::/0" = 40;
      "2002::/16" = 30;
      "::/96" = 20;
      "::ffff:0:0/96" = 100;
    };

    users.groups.${user} = { };
    users.users.${user} = {
      isNormalUser = true; # ログインして対話で初回設定をするため (dwarf は Tailscale SSH、daiv は sudo -iu hermes)
      description = "aide (Hermes Agent)";
      group = user;
      # wheel・docker には入れない (root 相当の権限を持たせない)
      extraGroups = [ ];
      shell = pkgs.bash;
      packages = cfg.agentPackages;
      # ログインしていなくても user manager を動かす。cron の worker が
      # systemd-run --user で使う user bus のため
      linger = true;
    };

    # git の設定を ~/.config/git に置く (上の gitConfig・gitIgnore)
    systemd.tmpfiles.rules = [
      "d ${home}/.config 0755 ${user} ${user} -"
      "d ${home}/.config/git 0755 ${user} ${user} -"
      "L+ ${home}/.config/git/config - - - - ${gitConfig}"
      "L+ ${home}/.config/git/ignore - - - - ${gitIgnore}"
    ];

    systemd.services.aide-egress-guard = {
      description = "Block the aide agent (hermes user) from reaching the home LAN";
      wantedBy = [ "multi-user.target" ];
      before = [ "network-pre.target" ];
      wants = [ "network-pre.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.nftables}/bin/nft -f ${egressRules}";
        ExecStop = "${pkgs.nftables}/bin/nft delete table inet aide_egress";
      };
    };
  };
}
