# aide (k1-c のパーソナル AI アシスタント) を動かす。dwarf は aide の専用機。
#
# ここが持つのは土台だけ。Hermes Agent 本体・実行ユーザー hermes・自宅 LAN への通信の遮断は
# daiv と共通の modules/aide/agent.nix にあり、ここには dwarf だけが持つもの
# (常駐サービス、自動更新、Tailscale Serve) を置く。
# aide の中身 (人格・スキル・cron) は private リポジトリ k1-c/aide の assistant/ を
# Hermes のプロファイル "aide" として入れる (aide-update が pull して install / update する)。
# 設計の背景は k1-c/aide の docs/decisions/0005-host-on-dwarf.md と 0007-verify-on-daiv.md。
#
# Hermes 公式の NixOS モジュール (services.hermes-agent) は使わない。あれは「管理モード」に
# なり、プロファイルの配布・Dashboard のパスワード設定・MCP の設定を拒むため。
# 本体はパッケージだけを使い、systemd のユニットをここで書く。
#
# 秘密情報 (API キー・Deploy Key・Dashboard のサインイン) は Nix に入れない
# (このリポジトリは公開で、/nix/store は誰でも読める)。
# 1Password にあり、k1-c/aide の scripts/provision-secrets.sh が手元から置く。
#
# 運用:
#   状態      systemctl status aide-gateway aide-dashboard
#   ログ      journalctl -u aide-gateway -f
#   すぐ反映  ssh hermes@dwarf aide-update   (普段は 15 分ごとのタイマー)
#   Hermes の更新  flake.nix の hermes-agent の tag と、modules/aide/agent.nix の version を上げて push する
{ config, lib, pkgs, ... }:

let
  hermes = config.aide.package;
  agentPackages = config.aide.agentPackages;

  user = "hermes"; # modules/aide/agent.nix が作るユーザー
  home = "/home/${user}";
  profile = "aide";
  profileDir = "${home}/.hermes/profiles/${profile}";
  dashboardPort = 9119;
  dashboardEnv = "${home}/.config/aide/dashboard.env";

  # 常駐サービスに共通の権限の絞り込み (Hermes 公式モジュールと同じ)
  hardening = {
    User = user;
    Group = user;
    WorkingDirectory = home;
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ReadWritePaths = [ home ];
    PrivateTmp = true;
  };

  # k1-c/aide を pull し、プロファイル aide を入れる / 更新する
  update = pkgs.writeShellApplication {
    name = "aide-update";
    runtimeInputs = agentPackages ++ [ pkgs.coreutils pkgs.systemd ];
    text = ''
      repo="$HOME/aide"
      wiki="$HOME/wiki"
      aide_key="$HOME/.ssh/aide_deploy_key"
      wiki_key="$HOME/.ssh/aide_wiki_deploy_key"
      force=false
      [ "''${1:-}" = --force ] && force=true

      if [ ! -f "$aide_key" ] || [ ! -f "$wiki_key" ]; then
        echo "aide-update: Deploy Key がまだ無い。手元で k1-c/aide の scripts/provision-secrets.sh を流す"
        exit 0
      fi

      changed=false

      # 設定リポジトリ (読み取り専用の Deploy Key)
      export GIT_SSH_COMMAND="ssh -i $aide_key -o IdentitiesOnly=yes"
      if [ ! -d "$repo/.git" ]; then
        git clone --quiet git@github.com:k1-c/aide.git "$repo"
        changed=true
      else
        before="$(git -C "$repo" rev-parse HEAD)"
        git -C "$repo" pull --quiet --ff-only
        [ "$(git -C "$repo" rev-parse HEAD)" != "$before" ] && changed=true
      fi

      # aide wiki (書き込み可の Deploy Key)。ここでは初回の clone だけ。以後は cron の wiki-sync.sh
      if [ ! -d "$wiki/.git" ]; then
        GIT_SSH_COMMAND="ssh -i $wiki_key -o IdentitiesOnly=yes" \
          git clone --quiet git@github.com:k1-c/aide-wiki.git "$wiki"
        git -C "$wiki" config core.sshCommand "ssh -i $wiki_key -o IdentitiesOnly=yes"
        git -C "$wiki" config user.name aide
        git -C "$wiki" config user.email aide@localhost
        git -C "$wiki" config pull.rebase true
      fi

      if [ ! -f "${profileDir}/distribution.yaml" ]; then
        hermes profile install "$repo/assistant" --yes
        # 配布物のインストールでは同梱スキル (google-workspace など) が入らない
        hermes -p ${profile} skills opt-in --sync
        # agent wiki の規約と操作手順 (Hermes 公式のオプションスキル)
        hermes -p ${profile} skills install official/research/llm-wiki --yes
        hermes profile use ${profile}
        changed=true
      elif [ "$changed" = true ] || [ "$force" = true ]; then
        # リポジトリの config.yaml を SSoT にするため --force-config で上書きする
        hermes profile update ${profile} --force-config --yes
        changed=true
      fi

      if [ "$changed" = true ]; then
        systemctl restart aide-gateway.service
        echo "aide-update: $(git -C "$repo" log -1 --format='%h %s') を反映した"
      fi
    '';
  };

  # LAN の遮断 (modules/aide/agent.nix) が効いていないときはエージェントを起動しない
  guarded = {
    requires = [ "aide-egress-guard.service" ];
    after = [ "aide-egress-guard.service" "network-online.target" ];
    wants = [ "network-online.target" ];
  };
in
{
  imports = [ ../../modules/aide/agent.nix ];

  # aide-update を hermes のシェルから流せるようにする (ssh hermes@dwarf aide-update)
  users.users.${user}.packages = lib.mkAfter [ update ];

  # Deploy Key で GitHub に繋ぐ。ホスト鍵は初回接続で信用せず、ここで固定する
  # (https://api.github.com/meta の ssh_keys)
  programs.ssh.knownHosts."github.com".publicKey =
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";

  # cron の実行とメッセージング連携
  systemd.services.aide-gateway = guarded // {
    description = "aide - Hermes gateway (cron, messaging)";
    wantedBy = [ "multi-user.target" ];
    after = guarded.after ++ [ "linger-users.service" ];
    wants = guarded.wants ++ [ "linger-users.service" ];
    # プロファイルが入るまで (aide-update の初回まで) は起動しない
    unitConfig.ConditionPathExists = "${profileDir}/distribution.yaml";
    path = agentPackages;
    environment.HOME = home;
    # user bus ができるまで待つ。gateway は起動時に一度だけ bus を探すため
    # (Hermes 公式モジュールと同じ)。見つからなくても gateway は起動する
    preStart = ''
      for _ in $(seq 1 50); do
        [ -S "/run/user/$(id -u)/bus" ] && break
        sleep 0.2
      done
    '';
    serviceConfig = hardening // {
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

  # Web UI。127.0.0.1 で待ち受け、Tailscale Serve が Tailnet にだけ HTTPS で出す
  systemd.services.aide-dashboard = guarded // {
    description = "aide - Hermes dashboard (served on the tailnet by Tailscale Serve)";
    wantedBy = [ "multi-user.target" ];
    unitConfig.ConditionPathExists = [ "${profileDir}/distribution.yaml" dashboardEnv ];
    path = agentPackages;
    environment.HOME = home;
    serviceConfig = hardening // {
      # サインインの ID・パスワード・署名鍵と公開 URL (provision-secrets.sh が置く)
      EnvironmentFile = dashboardEnv;
      ExecStart = "${hermes}/bin/hermes dashboard --host 127.0.0.1 --port ${toString dashboardPort} --no-open";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  systemd.services.aide-update = guarded // {
    description = "Pull k1-c/aide and install or update the aide profile";
    environment.HOME = home;
    serviceConfig = hardening // {
      Type = "oneshot";
      ExecStart = "${update}/bin/aide-update";
    };
  };

  systemd.timers.aide-update = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "15min";
    };
  };

  # hermes が自分のサービスだけを起動・再起動できるようにする (aide-update と運用のため)
  security.polkit.enable = true;
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          subject.user == "${user}" &&
          ["aide-gateway.service", "aide-dashboard.service"].indexOf(action.lookup("unit")) >= 0 &&
          ["start", "stop", "restart", "try-restart"].indexOf(action.lookup("verb")) >= 0) {
        return polkit.Result.YES;
      }
    });
  '';

  # Dashboard を Tailnet にだけ HTTPS で出す (インターネットには出ない)。
  # 設定は tailscaled の状態に残るので、起動のたびに同じ設定を入れ直すだけ
  systemd.services.aide-tailscale-serve = {
    description = "Serve the aide dashboard on the tailnet";
    wantedBy = [ "multi-user.target" ];
    after = [ "tailscaled.service" ];
    wants = [ "tailscaled.service" ];
    path = [ config.services.tailscale.package pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for _ in $(seq 1 60); do
        tailscale status >/dev/null 2>&1 && break
        sleep 2
      done
      tailscale serve --bg --https=443 http://127.0.0.1:${toString dashboardPort}
    '';
  };
}
