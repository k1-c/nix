# aide (k1-c のパーソナル AI アシスタント) を常時動かすホストの共通部分。
# 今は daiv (dwarf が直るまで) と dwarf が import する。Hermes Agent 本体・実行ユーザー hermes・
# 自宅 LAN への通信の遮断は ./agent.nix にあり、ここで import する。
# ここが持つのは: gateway の常駐サービス、aide 専用の Tailscale ノードと Tailscale Serve、
# GitHub のホスト鍵 (wiki の同期と dwarf の aide-update が Deploy Key で GitHub に繋ぐ)。
# 設計の背景は k1-c/aide の docs/decisions/0014 (gateway)、0015 (Tailnet)、0016 (daiv で動かす)。
#
# Hermes 公式の NixOS モジュール (services.hermes-agent) は使わない。あれは「管理モード」に
# なり、プロファイルの配布・サインインのパスワード設定・MCP の設定を拒むため。
# 本体はパッケージだけを使い、systemd のユニットをここで書く。
#
# Webapp は 127.0.0.1 で待ち受け、aide 専用の Tailscale ノード (tag:aide) の Tailscale Serve が
# Tailnet にだけ HTTPS で出す。このノードはホストの Tailscale とは別の tailscaled で、userspace
# モードで動く。ホストに経路を足さず、ホストの他のポートも出さない。誰が届くかは Tailnet の ACL
# (tag:aide) が決める。同じ名前のノードは Tailnet に 1 つだけなので、aide を動かすホストは 1 台にする。
#
# 初回だけ、ノードを Tailnet にログインさせる (k1-c/aide の docs/runbooks/host-setup.md):
#   sudo tailscale --socket=/run/aide-tailscale/tailscaled.sock up --hostname=aide --advertise-tags=tag:aide
#   sudo systemctl restart aide-tailscale-serve
#
# 運用:
#   状態      systemctl status aide-gateway   (Webapp は hermes で hermes -p aide webapp --status)
#   ログ      journalctl -u aide-gateway -f
#   ノード    sudo tailscale --socket=/run/aide-tailscale/tailscaled.sock status
{ config, lib, pkgs, ... }:

let
  hermes = config.aide.package;
  agentPackages = config.aide.agentPackages;
  tailscale = config.services.tailscale.package;

  user = "hermes"; # ./agent.nix が作るユーザー
  home = "/home/${user}";
  profile = "aide";
  profileDir = "${home}/.hermes/profiles/${profile}";
  # Webapp (gateway が配るブラウザ版の Hermes Desktop) の待ち受け。k1-c/aide の
  # assistant/config.yaml の webapp.port と同じにする。設定とサインインは k1-c/aide の側にある
  # (docs/decisions/0012-webapp-and-desktop.md)
  webappPort = 9120;
  # aide 専用の tailscaled の CLI の接続先
  tsSocket = "/run/aide-tailscale/tailscaled.sock";

  # LAN の遮断 (./agent.nix) が効いていないときはエージェントを起動しない
  guarded = {
    requires = [ "aide-egress-guard.service" ];
    after = [ "aide-egress-guard.service" "network-online.target" ];
    wants = [ "network-online.target" ];
  };
in
{
  imports = [ ./agent.nix ];

  options.aide.hardening = lib.mkOption {
    type = lib.types.attrs;
    readOnly = true;
    # 常駐サービスに共通の権限の絞り込み (Hermes 公式モジュールと同じ)。dwarf の aide-update も使う
    default = {
      User = user;
      Group = user;
      WorkingDirectory = home;
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ home ];
      PrivateTmp = true;
    };
    description = "hermes として動く常駐サービスの serviceConfig に足す権限の絞り込み。";
  };

  config = {
    # Deploy Key で GitHub に繋ぐ。ホスト鍵は初回接続で信用せず、ここで固定する
    # (https://api.github.com/meta の ssh_keys)
    programs.ssh.knownHosts."github.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";

    # 対話 (Webapp・Hermes Desktop・CLI)、cron の実行、メッセージング連携。
    # Hermes は 1 台の gateway (既定のプロファイル) がすべてのプロファイルを受け持つ作りだが、
    # aide は自分の gateway を持つ (k1-c/aide の assistant/config.yaml の gateway.standalone、ADR 0014)
    systemd.services.aide-gateway = guarded // {
      description = "aide - Hermes gateway (Webapp, cron, messaging)";
      wantedBy = [ "multi-user.target" ];
      after = guarded.after ++ [ "linger-users.service" ];
      wants = guarded.wants ++ [ "linger-users.service" ];
      # プロファイルが入るまで (dwarf は aide-update、daiv は install-local.sh の初回まで) は起動しない
      unitConfig.ConditionPathExists = "${profileDir}/distribution.yaml";
      path = agentPackages;
      environment = config.aide.agentEnvironment // { HOME = home; };
      # user bus ができるまで待つ。gateway は起動時に一度だけ bus を探すため
      # (Hermes 公式モジュールと同じ)。見つからなくても gateway は起動する
      preStart = ''
        for _ in $(seq 1 50); do
          [ -S "/run/user/$(id -u)/bus" ] && break
          sleep 0.2
        done
      '';
      serviceConfig = config.aide.hardening // {
        ExecStart = "${hermes}/bin/hermes -p ${profile} gateway run";
        # 終了コードの扱いは Hermes が自分で書く unit (hermes gateway install) に合わせる
        #   75: 再起動の依頼、78: 設定の誤り (再起動しても直らない)
        Restart = "always";
        RestartSec = 5;
        RestartForceExitStatus = 75;
        SuccessExitStatus = 75;
        RestartPreventExitStatus = 78;
        KillMode = "mixed";
        TimeoutStopSec = 300; # 実行中の cron が終わるのを待つ
      };
    };

    # hermes が自分のサービスだけを起動・再起動できるようにする (dwarf の aide-update と運用のため)
    security.polkit.enable = true;
    security.polkit.extraConfig = ''
      polkit.addRule(function (action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units" &&
            subject.user == "${user}" &&
            action.lookup("unit") == "aide-gateway.service" &&
            ["start", "stop", "restart", "try-restart"].indexOf(action.lookup("verb")) >= 0) {
          return polkit.Result.YES;
        }
      });
    '';

    # aide 専用の Tailscale ノード。ホストの tailscaled とは状態もポートも分ける。
    # userspace モードなので root は要らない (TUN を作らず、ホストに経路も DNS も足さない)
    systemd.services.aide-tailscaled = {
      description = "Tailscale node of the aide Webapp (userspace networking)";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        ExecStart = "${tailscale}/bin/tailscaled --tun=userspace-networking"
          + " --statedir=/var/lib/aide-tailscale --socket=${tsSocket} --port=0";
        DynamicUser = true;
        StateDirectory = "aide-tailscale";
        StateDirectoryMode = "0700";
        RuntimeDirectory = "aide-tailscale";
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    # Webapp を aide のノードから Tailnet にだけ HTTPS で出す (インターネットには出ない)。
    # 設定はノードの状態に残るので、起動のたびに同じ設定を入れ直すだけ。
    # ノードがまだログインしていなければ何もしない (ログインしたらこのサービスを再起動する)
    systemd.services.aide-tailscale-serve = {
      description = "Serve the aide Webapp on the tailnet";
      wantedBy = [ "multi-user.target" ];
      requires = [ "aide-tailscaled.service" ];
      after = [ "aide-tailscaled.service" ];
      path = [ tailscale pkgs.coreutils pkgs.jq ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        state() { tailscale --socket=${tsSocket} status --json 2>/dev/null | jq -r '.BackendState // ""'; }
        for _ in $(seq 1 30); do
          [ "$(state)" = Running ] && break
          sleep 2
        done
        if [ "$(state)" != Running ]; then
          echo "aide のノードが Tailnet にログインしていない。ログインしてから、このサービスを再起動する"
          exit 0
        fi
        tailscale --socket=${tsSocket} serve --bg --https=443 http://127.0.0.1:${toString webappPort}
      '';
    };
  };
}
