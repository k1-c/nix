{ config, lib, pkgs, ... }:

let
  # 常時ブロックするサイト。/etc/hosts で名前解決を潰すので、ブラウザを問わず効く
  # (Focus モードと違って ON/OFF は無い。少しのあいだ外すなら x-allow、
  # ずっと外すならここを直して rebuild する)。
  # hosts はワイルドカードを書けないので、サブドメインは 1 つずつ並べる。
  blockedHosts = lib.concatMap (domain: [
    domain
    "www.${domain}"
    "mobile.${domain}"
  ]) [
    "x.com"
    "twitter.com" # x.com へリダイレクトされる旧ドメイン
  ];

  # x-allow: ブロックを一時的に外し、時間が来たら戻す (./x-allow.sh)。
  # blockedHosts をすべて外す。今は X だけなので x-allow という名前にしている。
  xAllowCtl = pkgs.writeShellApplication {
    name = "x-allow-ctl";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      config.systemd.package
    ];
    text = ''
      BLOCKED_HOSTS=${lib.escapeShellArg (lib.concatStringsSep " " blockedHosts)}
      DEFAULT_DURATION=10m
      STATE_FILE=/run/x-allow.until
      UNIT=x-allow-restore
    ''
    + builtins.readFile ./x-allow.sh;
  };

  # ユーザーが叩く入口。書き換え系は sudo 経由で ctl に渡す。
  # sudoers は ctl のストアパスに対して NOPASSWD を付けるので、ここでも同じパスを直接呼ぶ。
  xAllow = pkgs.writeShellApplication {
    name = "x-allow";
    text = ''
      case "''${1:-}" in
      status | help | -h | --help) ;;
      *)
        if ((EUID != 0)); then
          exec /run/wrappers/bin/sudo ${xAllowCtl}/bin/x-allow-ctl "$@"
        fi
        ;;
      esac
      exec ${xAllowCtl}/bin/x-allow-ctl "$@"
    '';
  };
in
{
  networking.networkmanager.enable = true;

  networking.hosts = {
    "0.0.0.0" = blockedHosts;
    "::" = blockedHosts;
  };

  environment.systemPackages = [ xAllow ];

  # ブロックに戻す (縛りを強める) 方はパスワード不要。許可するときは sudo のパスワードを求める。
  # 既定の wheel ルール (mkOrder 600) より後ろに並ぶので、こちらが優先される。
  security.sudo.extraRules = [
    {
      groups = [ "wheel" ];
      commands = [
        {
          command = "${xAllowCtl}/bin/x-allow-ctl off";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];
}
