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
{ : >&9; } 2>/dev/null && touch "$T/leak"
case "$*" in
*hdmi_rxsense*) cat "$T/rx" ;;
*dumpsys\ audio*) echo "  players:"; [ -f "$T/playing" ] && echo "  ID:1 -- state:started -- attr:AudioAttributes: usage=USAGE_MEDIA"; echo "  ducked players piids:" ;;
*dumpsys\ activity*) [ -f "$T/photo" ] && pkg=com.xiaobaifile.tv || pkg=$(cat "$T/app"); echo "    mResumedActivity: ActivityRecord{9f8098d u0 $pkg/.MainActivity t1423}" ;;
*PhotoViewActivity*) [ -f "$T/dismiss" ] || touch "$T/photo" ;;
*tinyplay*) [ -f "$T/busy" ] && { rm "$T/busy"; echo "Unable to open PCM device"; } || echo "Playing sample: 2 ch" ;;
*keyevent*) rm -f "$T/photo" ;;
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
printf '#!/bin/sh\necho "sleep $*" >>"$T/log"\n' >"$T/bin/sleep"
printf '#!/bin/sh\n:\n' >"$T/bin/flock"
chmod +x "$T/bin/"*
echo com.dh.myembyapp >"$T/app"
echo 1 >"$T/rx"
export T PATH="$T/bin:$PATH" STATE="$T/state" APPLOG="$T/app.log" FAKE_DAY=2026-12-01

q() { sh "$here/tvquota.sh" "$@"; }
fail() { echo "FAIL: $*"; exit 1; }
clips() { grep -o 'tvquota/[a-z0-9]*\.wav' "$T/log" | tr '\n' ' '; }

# 没在播放不计时
q tick
grep -q '2026-12-01 0 0' "$T/state" || fail "未播放也计时了"

# 盒子在播但电视关着：不计时，回桌面让视频停下，免得进度往后跑
touch "$T/playing"; echo 0 >"$T/rx"; : >"$T/log"; q tick
grep -q '2026-12-01 0 0' "$T/state" || fail "电视关着也计时了"
grep -q 'keyevent HOME' "$T/log" || fail "电视关着没回桌面"
# 电视关着、没在播：不按键
rm "$T/playing"; : >"$T/log"; q tick; touch "$T/playing"
grep -q keyevent "$T/log" && fail "没在播也按了键"
# 读不到电视信号：照常计时，免得漏计
: >"$T/rx"; q tick
grep -q '2026-12-01 1 0' "$T/state" || fail "读不到电视信号时没计时"
grep -q keyevent "$T/log" && fail "电视没关也按了键"
echo 1 >"$T/rx"; rm "$T/playing" "$T/state" "$APPLOG"

# 连续看满 15 分钟：提醒休息，画面停一会儿（看远处）再回到节目
n() { i=0; while [ $i -lt "$1" ]; do q tick; i=$((i + 1)); done; }
export LIMIT=200
touch "$T/playing"; : >"$T/log"
n 14; [ -z "$(clips)" ] || fail "不到 15 分钟就提醒休息: $(clips)"
n 1; [ "$(clips)" = "tvquota/rest.wav " ] || fail "连续 15 分钟没提醒休息: $(clips)"
grep -qE '^sleep (1[0-9]|20)$' "$T/log" || fail "休息画面没停够"
grep -q 'keyevent BACK' "$T/log" || fail "休息后没回到节目"
# 中途停 4 分钟（换视频、暂停）接着算
: >"$T/log"; n 10; rm "$T/playing"; n 4; touch "$T/playing"; n 5
[ "$(clips)" = "tvquota/rest.wav " ] || fail "短暂停下后没接着算: $(clips)"
# 停满 5 分钟（关电视、去玩了）重新算
: >"$T/log"; n 10; rm "$T/playing"; n 5; touch "$T/playing"; n 14
[ -z "$(clips)" ] || fail "停了 5 分钟还接着算: $(clips)"
export LIMIT=45; rm "$T/playing" "$T/state" "$APPLOG"

# 播放 44 分钟：第 15、30 分钟提醒休息，剩 10/5 分钟提醒时间，不断网
touch "$T/playing"; : >"$T/log"
n 44
[ "$(clips)" = "tvquota/rest.wav tvquota/rest.wav tvquota/warn10.wav tvquota/warn5.wav " ] || fail "提醒不对: $(clips)"
[ "$(grep -c 'keyevent BACK' "$T/log")" = 4 ] || fail "提醒后没有回到原节目"
[ ! -f "$T/blocked" ] || fail "没到 45 分钟就断网了"

# 第 45 分钟：结束短片 + 断网；之后还在播就回桌面
q tick
clips | grep -q 'end.wav' || fail "没有结束提醒"
[ -f "$T/blocked" ] || fail "到点没断网"
# 断网拦不住 App 已缓存的视频：要关掉 App，且在结束提醒之后（先让它联网存好进度）
sed -n '/end.wav/,$p' "$T/log" | grep -q 'am force-stop com.dh.myembyapp' || fail "到点没关掉 App"
: >"$T/log"; q tick
grep -q 'am force-stop com.dh.myembyapp' "$T/log" || fail "超时后还在播没关掉 App"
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

# 提醒被人提前关掉：不能再按返回，否则会退出正在看的视频
echo "2026-12-02 34 0" >"$STATE"; : >"$T/log"; touch "$T/dismiss"; q tick; rm "$T/dismiss"
clips | grep -q 'warn10.wav' || fail "没有提醒"
grep -q 'keyevent BACK' "$T/log" && fail "提醒已关闭还按了返回"

# 声卡还被视频占着：重试到能放出声音，成功后不重复放
echo "2026-12-02 39 0" >"$STATE"; : >"$T/log"; touch "$T/busy"; q tick
[ "$(clips)" = "tvquota/warn5.wav tvquota/warn5.wav " ] || fail "声卡忙时重试不对: $(clips)"

# adb 会留下后台进程：不能让它继承锁，否则之后每次 tick 都拿不到锁
[ ! -f "$T/leak" ] || fail "adb 继承了锁文件"

echo "全部通过"
