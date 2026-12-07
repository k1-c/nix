{ pkgs, ... }:

# YubiKey (ISMS 用のハードウェア認証キー)。
# ブラウザの WebAuthn / パスキーと SSH の FIDO 鍵 (ed25519-sk) は、このモジュール
# 無しでも使える (systemd の 60-fido-id.rules が FIDO デバイスに uaccess を付け、
# OpenSSH に ssh-sk-helper が入っている)。ここで足すのはそれ以外の機能の分。
# サーバーの dwarf には不要なので、modules/default.nix ではなく使うホストで import する。
{
  # CCID 経由の機能 (OATH = TOTP、PIV、OpenPGP) は pcscd が無いと使えない。
  # ykman oath / ykman piv / Yubico Authenticator もこれを通して YubiKey と話す。
  services.pcscd.enable = true;

  # OTP インターフェース (Yubico OTP・チャレンジレスポンス) を一般ユーザーで扱うための
  # udev ルール。60-fido-id.rules は FIDO インターフェースしか対象にしない。
  services.udev.packages = [ pkgs.yubikey-personalization ];

  environment.systemPackages = with pkgs; [
    yubikey-manager   # ykman: 型番・ファームウェアの確認、FIDO2 PIN の設定
    yubioath-flutter  # Yubico Authenticator: TOTP の GUI
    libfido2          # fido2-token: FIDO2 デバイスの確認
    pam_u2f           # pamu2fcfg: ログイン・sudo に使う時の鍵登録用 (PAM 設定はまだ入れない)
  ];
}
