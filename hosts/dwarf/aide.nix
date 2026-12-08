# aide (k1-c のパーソナル AI アシスタント) を動かす。dwarf は aide の専用機。
#
# 常時動かすホストの共通部分 (gateway の常駐サービス、aide 専用の Tailscale ノードと Serve) は
# modules/aide/host.nix、Hermes Agent 本体・実行ユーザー hermes・自宅 LAN への通信の遮断は
# modules/aide/agent.nix にある。ここには dwarf だけが持つ自動更新 (aide-update) を置く。
# aide の中身 (人格・スキル・cron) は private リポジトリ k1-c/aide の assistant/ を
# Hermes のプロファイル "aide" として入れる (aide-update が pull し、k1-c/aide の
# scripts/apply-profile.sh で install / update する。daiv も同じスクリプトを使う)。
# 設計の背景は k1-c/aide の docs/decisions/0005-host-on-dwarf.md と 0016 (dwarf が直るまで daiv で動かす)。
#
# 秘密情報 (Deploy Key・Webapp のサインイン) は Nix に入れない
# (このリポジトリは公開で、/nix/store は誰でも読める)。
# 1Password にあり、k1-c/aide の scripts/provision-secrets.sh が手元から置く。
#
# 運用 (状態とログは modules/aide/host.nix):
#   すぐ反映  ssh hermes@dwarf aide-update   (普段は 15 分ごとのタイマー)
#   Hermes の更新  flake.nix の hermes-agent の tag と、modules/aide/agent.nix の version を上げて push する
{ config, lib, pkgs, ... }:

let
  agentPackages = config.aide.agentPackages;
  hardening = config.aide.hardening; # modules/aide/host.nix

  user = "hermes"; # modules/aide/agent.nix が作るユーザー
  home = "/home/${user}";
  profile = "aide";
  profileDir = "${home}/.hermes/profiles/${profile}";

  # k1-c/aide を pull し、プロファイル aide を入れる / 更新する
  update = pkgs.writeShellApplication {
    name = "aide-update";
    runtimeInputs = agentPackages ++ [ pkgs.bash pkgs.coreutils pkgs.systemd ];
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

      # 初回は install (同梱スキル・llm-wiki・プラグインの導入を含む)、2 回目からは update。
      # 手順は k1-c/aide の scripts/apply-profile.sh にあり、daiv で試すときも同じものを流す
      if [ ! -f "${profileDir}/distribution.yaml" ] || [ "$changed" = true ] || [ "$force" = true ]; then
        bash "$repo/scripts/apply-profile.sh" "$repo/assistant"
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
  imports = [ ../../modules/aide/host.nix ];

  # aide-update を hermes のシェルから流せるようにする (ssh hermes@dwarf aide-update)
  users.users.${user}.packages = lib.mkAfter [ update ];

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
}
