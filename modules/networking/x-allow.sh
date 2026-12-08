# x-allow-ctl: /etc/hosts での X のブロックを一時的に外し、時間が来たら戻す。
# 冒頭の変数 (BLOCKED_HOSTS DEFAULT_DURATION STATE_FILE UNIT) は default.nix が前置する。
#
# /etc/hosts は、NixOS が /etc/static/hosts へのシンボリックリンクとして置く。
# 許可するときは、ブロックしている名前を抜いた普通のファイルに差し替え、戻すときはリンクを張り直す。
# nixos-rebuild switch・再起動・毎日の自動更新のときも NixOS がリンクを張り直すので、そこでも戻る。
#
# 戻す時刻は systemd-run の一時タイマーが持つ。OnCalendar (実時間) なので、スリープを挟んでも
# 時刻を過ぎていれば復帰後すぐに戻す。STATE_FILE は status で残り時間を出すためだけのもの。

hosts=/etc/hosts
static=/etc/static/hosts
# 差し替えは同じディレクトリに作ってから rename する (読んでいるプロセスに書きかけを見せない)
tmp=/etc/.hosts.x-allow.tmp

die() {
  echo "x-allow: $*" >&2
  exit 1
}

usage() {
  cat <<EOF
使い方: x-allow [時間 | off | status]
  (時間)   X を許可し、時間が来たらブロックに戻す (既定 $DEFAULT_DURATION、sudo)。
           許可中に実行すると、戻す時刻をそこから置き直す
  off      すぐブロックに戻す。パスワード不要
  status   状態を表示

時間の書式: 10 (分) / 10m / 1h / 1h30m
EOF
}

require_root() {
  if ((EUID != 0)); then
    die "root 権限が必要です (x-allow コマンド経由で実行してください)"
  fi
}

is_blocked() {
  [[ -L $hosts && $(readlink "$hosts") == "$static" ]]
}

read_until() {
  local v=""
  if [[ -f $STATE_FILE ]]; then v=$(<"$STATE_FILE"); fi
  if [[ $v =~ ^[0-9]+$ ]]; then printf '%s' "$v"; fi
}

# epoch 秒 → "15:30" (今日以外は "11/04 15:30")
fmt_time() {
  if [[ $(date -d "@$1" +%F) == "$(date +%F)" ]]; then
    date -d "@$1" +%H:%M
  else
    date -d "@$1" '+%m/%d %H:%M'
  fi
}

# 秒 → "1h05m" / "12m" (分は切り上げ)
fmt_duration() {
  local total=$((($1 + 59) / 60))
  if ((total >= 60)); then
    printf '%dh%02dm' $((total / 60)) $((total % 60))
  else
    printf '%dm' "$total"
  fi
}

# "10" / "10m" / "1h" / "1h30m" → 秒
parse_duration() {
  local s=${1,,} h=0 m=0
  if [[ -z $s || ! $s =~ ^(([0-9]+)h)?(([0-9]+)(m|min)?)?$ ]]; then
    die "時間の書式が不正です: $1 (例: 10m, 1h, 1h30m)"
  fi
  if [[ -n ${BASH_REMATCH[2]} ]]; then h=$((10#${BASH_REMATCH[2]})); fi
  if [[ -n ${BASH_REMATCH[4]} ]]; then m=$((10#${BASH_REMATCH[4]})); fi
  local secs=$((h * 3600 + m * 60))
  ((secs >= 60)) || die "1 分以上を指定してください"
  echo "$secs"
}

# /etc/static/hosts から、ブロックしている名前を抜いた hosts を出す。
# 名前を抜いた行は空白 1 つで詰め直し、名前が 1 つも残らない行は消す。ほかの行はそのまま
unblocked_hosts() {
  awk -v blocked="$BLOCKED_HOSTS" '
    BEGIN { n = split(blocked, b, " "); for (i = 1; i <= n; i++) skip[b[i]] = 1 }
    /^[[:space:]]*(#|$)/ { print; next }
    {
      line = $1; removed = 0
      for (i = 2; i <= NF; i++) {
        if ($i in skip) removed++
        else line = line " " $i
      }
      if (removed == 0) print
      else if (NF - 1 > removed) print line
    }
  ' "$static"
}

stop_timer() {
  systemctl stop "$UNIT.timer" 2>/dev/null || true
}

restore_hosts() {
  if ! is_blocked; then
    ln -sfn "$static" "$tmp"
    mv -fT "$tmp" "$hosts"
    echo "X をブロックに戻しました"
  fi
  rm -f "$STATE_FILE"
}

cmd_allow() {
  require_root
  (($# <= 1)) || die "使い方: x-allow [時間 (例: 10m, 1h)]"
  local secs end_at
  secs=$(parse_duration "${1:-$DEFAULT_DURATION}")
  end_at=$(($(date +%s) + secs))

  # 戻すタイマーを先に置く。hosts の差し替えで失敗しても、外れたままにはならない。
  # 許可中に呼ばれたら、前のタイマーを捨てて置き直す
  stop_timer
  systemd-run --quiet --collect --unit="$UNIT" \
    --on-calendar="$(date -d "@$end_at" '+%F %T')" \
    --timer-property=AccuracySec=1s \
    --timer-property=RemainAfterElapse=no \
    "$(readlink -f "$0")" restore
  echo "$end_at" >"$STATE_FILE"

  unblocked_hosts >"$tmp"
  chmod 0644 "$tmp"
  mv -fT "$tmp" "$hosts"
  echo "X を許可しました。$(fmt_time "$end_at") にブロックに戻します (すぐ戻す: x-allow off)"
}

# タイマーから呼ばれる
cmd_restore() {
  require_root
  restore_hosts
}

cmd_off() {
  require_root
  stop_timer
  if is_blocked; then
    rm -f "$STATE_FILE"
    echo "X はブロック中です"
    return
  fi
  restore_hosts
}

cmd_status() {
  if is_blocked; then
    echo "X: ブロック中"
    return
  fi
  local now end_at
  now=$(date +%s)
  end_at=$(read_until)
  if [[ -n $end_at ]] && ((now < end_at)); then
    echo "X: 許可中 ($(fmt_time "$end_at") まで / 残り $(fmt_duration $((end_at - now))))"
  else
    echo "X: 許可中 (戻す時刻が見つかりません。戻すには: x-allow off)"
  fi
}

case ${1:-} in
off) cmd_off ;;
restore) cmd_restore ;;
status) cmd_status ;;
help | -h | --help) usage ;;
*) cmd_allow "$@" ;;
esac
