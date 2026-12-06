{ pkgs, ... }:

let
  # 放置しても勝手にサスペンドしないようにする (サーバーとしても使うホスト向け)。
  # 明示的なサスペンド (メニューの Suspend / `systemctl suspend`) は従来どおり効く。
  # logind の IdleAction は既定で ignore なので、放置サスペンドの出どころは
  # デスクトップ側のアイドル管理だけ。COSMIC と Plasma の分をここで止める
  # (Hyprland はアイドル管理デーモンを入れていないので何もしない)。
  #
  # どちらもユーザー側の設定は握らず、システム既定として置く。各 DE の設定画面で
  # サスペンドを設定し直すとユーザー側に書かれ、そちらが優先される。
  #
  # COSMIC: cosmic-idle が放置時間を測って `systemctl suspend` を呼ぶ。
  # 設定は cosmic-config の com.system76.CosmicIdle/v1/<キー> で、値はミリ秒の
  # Option<u32> を RON で書いたもの (None で無効)。cosmic-config はユーザー側
  # (~/.config/cosmic/...) に無いキーを XDG_DATA_DIRS 配下の share/cosmic/... から
  # 読むので、そこへ置く (cosmic-settings が自分の既定値を置いているのと同じ場所)。
  # 画面消灯 (screen_off_time) は既定のまま残す。
  # cosmic-idle はシステム既定の変更を監視しないので、反映には再ログインが要る。
  cosmicIdleDefaults = pkgs.runCommand "cosmic-idle-no-suspend" { } ''
    dir=$out/share/cosmic/com.system76.CosmicIdle/v1
    mkdir -p "$dir"
    echo None > "$dir/suspend_on_ac_time"
    echo None > "$dir/suspend_on_battery_time"
  '';
in
{
  environment.systemPackages = [ cosmicIdleDefaults ];

  # Plasma: PowerDevil の自動サスペンド。KConfig は XDG_CONFIG_DIRS の /etc/xdg を
  # ~/.config の下に重ねて読むので、ここに置いた値がシステム既定になる。
  # AutoSuspendAction=0 は「何もしない」(plasma-manager の autoSuspend.action = "nothing" と同じ値)。
  environment.etc."xdg/powerdevilrc".text = ''
    [AC][SuspendAndShutdown]
    AutoSuspendAction=0

    [Battery][SuspendAndShutdown]
    AutoSuspendAction=0

    [LowBattery][SuspendAndShutdown]
    AutoSuspendAction=0
  '';
}
