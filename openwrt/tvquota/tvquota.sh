#!/bin/sh
# 电视盒子每日观看限额（跑在 OpenWrt 路由器上）
#   cron 每分钟:  * * * * * /root/tvquota.sh tick
#   大人命令:     tvquota.sh status | add <分钟> | reset
# 盒子在播放（音频 USAGE_MEDIA state:started）才计 1 分钟；连续看满 15 分钟提醒休息，剩 10/5 分钟提醒时间，到点关 App 并断网。
BOX=${BOX:-192.168.6.196:5555}
MAC=${MAC:-a0:67:20:65:f0:94}
LIMIT=${LIMIT:-35}   # 2026-12-14 从 45 减到 35，过渡到 30
STATE=${STATE:-/etc/tvquota.state}   # 一行：日期 已用分钟 加时分钟 连续分钟 已停分钟
APPLOG=${APPLOG:-/etc/tvquota.log}   # 每计 1 分钟一行：日期 时刻 包名
CLIPS=/sdcard/tvquota
VIEWER=com.xiaobaifile.tv/.view.PhotoViewActivity   # 它的视频播放要下载插件（已失效），只能看图

# 9>&-：adb 会拉起常驻后台进程，不能让它继承并一直占着 tick 的锁
box() { adb -s "$BOX" shell "$@" 2>/dev/null 9>&- | tr -d '\r'; }

load() {
	today=$(date +%F)
	read -r day used bonus run idle 2>/dev/null <"$STATE"
	[ "$day" = "$today" ] || { used=0; bonus=0; run=0; idle=0; }
	run=${run:-0}; idle=${idle:-0}
	limit=$((LIMIT + bonus))
}
save() { echo "$today $used $bonus $run $idle" >"$STATE"; }

playing() {
	adb connect "$BOX" >/dev/null 2>&1 9>&-
	box dumpsys audio | sed -n '/^  players:/,/ducked players/p' | grep -q 'state:started.*usage=USAGE_MEDIA' || return 1
	# 电视关着时 rxsense 为 0（hpd_state 不变）：回桌面让视频停下（Emby 不认暂停键），免得进度往后跑；读不到时照常计时，免得漏计
	[ "$(box cat /sys/class/amhdmitx/amhdmitx0/hdmi_rxsense/cable.0/state)" != 0 ] || { box input keyevent HOME; return 1; }
}

fg_app() { box dumpsys activity activities | sed -n 's/.*mResumedActivity.* u0 \([^/]*\)\/.*/\1/p' | head -1; }

app_name() {
	case "$1" in
	com.player.diyp2020) echo 直播 ;;
	com.dh.myembyapp) echo Emby ;;
	com.amazon.firetv.youtube) echo Youtube ;;
	*) echo "${1:-未知}" ;;
	esac
}

# prerouting 最前面丢包：先于 OpenClash 劫持和 conntrack，正在播的流也会立刻断；IPTV(udpxy) 一并断
block() {
	nft list table inet tvquota >/dev/null 2>&1 && return
	nft -f - <<EOF
table inet tvquota {
	chain pre {
		type filter hook prerouting priority -300;
		ether saddr $MAC tcp sport 5555 accept
		ether saddr $MAC udp dport 67 accept
		ether saddr $MAC drop
	}
}
EOF
}
unblock() { nft delete table inet tvquota 2>/dev/null; }

# 全屏图 + 直接写声卡（hw:1,1 = HDMI）；图片盖住后视频暂停，声卡要等几秒才释放，所以重试
clip() {
	box am start -n "$VIEWER" -d "file://$CLIPS/$1.png" -t image/png >/dev/null
	for _ in 1 2 3 4 5 6 7 8; do
		sleep 1
		box tinyplay "$CLIPS/$1.wav" -D 1 -d 1 | grep -q '^Playing' && return
	done
}
# 只在提醒还在屏幕上时按返回，否则会退出正在看的视频；$2：放完语音后画面再停几秒
warn() { clip "$1"; [ -z "$2" ] || sleep "$2"; [ "$(fg_app)" != "${VIEWER%%/*}" ] || box input keyevent BACK; }

# 断网拦不住已缓存的视频，回桌面后再进去还能接着放，所以要关掉 App
stop_app() { box input keyevent HOME; box am force-stop "$1"; }

tick() {
	load
	if [ "$used" -ge "$limit" ]; then
		block
		playing && stop_app "$(fg_app)"   # 断网后还在放本地或已缓存的视频
		save
		return
	fi
	unblock
	# 停满 5 分钟（关电视、去玩了）才算休息过；换视频、短暂停不打断“连续”
	playing || { idle=$((idle + 1)); [ "$idle" -lt 5 ] || run=0; save; return; }
	used=$((used + 1)); run=$((run + 1)); idle=0
	save
	pkg=$(fg_app)
	echo "$today $(date +%T) ${pkg:-未知}" >>"$APPLOG"
	case $((limit - used)) in
	10) warn warn10 ;;
	5) warn warn5 ;;
	0) clip end; stop_app "$pkg"; block ;;
	*) [ "$run" -lt 15 ] || { run=0; save; warn rest 12; } ;;   # 和时间提醒同一分钟时，顺延到下一分钟
	esac
}

case "$1" in
tick)
	exec 9>/tmp/tvquota.lock
	flock -n 9 || exit 0
	tick
	;;
add)
	load
	bonus=$((bonus + ${2:?用法: add <分钟>}))
	save
	tick
	echo "已加 $2 分钟"
	;;
reset)
	rm -f "$STATE"
	unblock
	;;
status)
	load
	echo "今天 $today：已看 $used / $limit 分钟（含加时 $bonus）"
	grep "^$today " "$APPLOG" 2>/dev/null | awk '{print $NF}' | sort | uniq -c | while read -r n pkg; do
		echo "  $(app_name "$pkg") $n 分钟"
	done
	nft list table inet tvquota >/dev/null 2>&1 && echo "状态：已断网" || echo "状态：可以看"
	;;
*) echo "用法: $0 tick|status|add <分钟>|reset" >&2; exit 1 ;;
esac
