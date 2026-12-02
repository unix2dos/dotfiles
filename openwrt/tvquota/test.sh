#!/bin/sh
# 本地自测：用假的 adb/nft/date/sleep/flock 跑 tvquota.sh 的计时逻辑。用法: sh test.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
cat >"$T/bin/adb" <<'EOF'
#!/bin/sh
echo "adb $*" >>"$T/log"
case "$*" in
*hpd_state*) echo 1 ;;
*dumpsys\ audio*) echo "  players:"; [ -f "$T/playing" ] && echo "  ID:1 -- state:started -- attr:AudioAttributes: usage=USAGE_MEDIA"; echo "  ducked players piids:" ;;
*dumpsys\ activity*) echo "    mResumedActivity: ActivityRecord{9f8098d u0 $(cat "$T/app")/.MainActivity t1423}" ;;
esac
EOF
cat >"$T/bin/nft" <<'EOF'
#!/bin/sh
case "$1" in
list) [ -f "$T/blocked" ] ;;
-f) cat >/dev/null; touch "$T/blocked" ;;
delete) rm -f "$T/blocked" ;;
esac
EOF
printf '#!/bin/sh\n[ "$1" = +%%T ] && echo 17:19:00 || echo "$FAKE_DAY"\n' >"$T/bin/date"
printf '#!/bin/sh\n:\n' >"$T/bin/sleep"
printf '#!/bin/sh\n:\n' >"$T/bin/flock"
chmod +x "$T/bin/"*
echo com.dh.myembyapp >"$T/app"
export T PATH="$T/bin:$PATH" STATE="$T/state" APPLOG="$T/app.log" FAKE_DAY=2026-12-01

q() { sh "$here/tvquota.sh" "$@"; }
fail() { echo "FAIL: $*"; exit 1; }
clips() { grep -o 'tvquota/[a-z0-9]*\.mp4' "$T/log" | tr '\n' ' '; }

# 没在播放不计时
q tick
grep -q '2026-12-01 0 0' "$T/state" || fail "未播放也计时了"

# 播放 44 分钟：只在剩 10/5 分钟时提醒，不断网
touch "$T/playing"
i=0; while [ $i -lt 44 ]; do q tick; i=$((i + 1)); done
[ "$(clips)" = "tvquota/warn10.mp4 tvquota/warn5.mp4 " ] || fail "提醒不对: $(clips)"
[ ! -f "$T/blocked" ] || fail "没到 45 分钟就断网了"

# 第 45 分钟：结束短片 + 断网；之后还在播就回桌面
q tick
clips | grep -q 'end.mp4' || fail "没有结束提醒"
[ -f "$T/blocked" ] || fail "到点没断网"
: >"$T/log"; q tick
grep -q 'keyevent HOME' "$T/log" || fail "超时后还在播没回桌面"
grep -q '2026-12-01 45 0' "$T/state" || fail "超时后还在计时"

# 按 App 统计：只记计时的分钟
q status | grep -q 'Emby 45 分钟' || fail "按 App 统计不对: $(q status)"

# 日志带时刻；旧格式（无时刻）的行仍计入统计；读不到 App 时显示未知
grep -qx '2026-12-01 17:19:00 com.dh.myembyapp' "$APPLOG" || fail "日志没有时刻: $(head -1 "$APPLOG")"
cp "$APPLOG" "$T/app.bak"
echo '2026-12-01 com.dh.myembyapp' >>"$APPLOG"
q status | grep -q 'Emby 46 分钟' || fail "旧格式没计入: $(q status)"
cp "$T/app.bak" "$APPLOG"

# 加时 15 分钟：立即恢复网络
q add 15 >/dev/null
[ ! -f "$T/blocked" ] || fail "加时后没恢复网络"

# 第二天清零并恢复
q add -15 >/dev/null; q tick; [ -f "$T/blocked" ] || fail "取消加时后应断网"
FAKE_DAY=2026-12-02; rm "$T/playing"; q tick
[ ! -f "$T/blocked" ] || fail "新的一天没恢复网络"
grep -q '2026-12-02 0 0' "$T/state" || fail "新的一天没清零"

# 新的一天分 App 统计：只算当天
touch "$T/playing"; echo com.amazon.firetv.youtube >"$T/app"; q tick; q tick
echo com.player.diyp2020 >"$T/app"; q tick
s=$(q status)
echo "$s" | grep -q 'Youtube 2 分钟' && echo "$s" | grep -q '直播 1 分钟' || fail "第二天按 App 统计不对: $s"
echo "$s" | grep -q Emby && fail "统计混进了前一天: $s"
: >"$T/app"; q tick
q status | grep -q '未知 1 分钟' || fail "读不到 App 时显示不对: $(q status)"

echo "全部通过"
