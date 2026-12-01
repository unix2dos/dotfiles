#!/bin/sh
# 在 Mac 上生成提醒短片并推到盒子：sh make-clips.sh [盒子地址]
set -e
BOX=${1:-192.168.6.196:5555}
out=$(mktemp -d)

mk() { # 文件名 背景色 语音（孩子不识字，画面只用颜色区分）
	say -v Tingting -r 160 -o "$out/$1.aiff" "$3"
	ffmpeg -loglevel error -y -f lavfi -i "color=c=$2:s=1280x720:r=25" -i "$out/$1.aiff" \
		-af "apad=pad_dur=1" -shortest -c:v libx264 -pix_fmt yuv420p -c:a aac "$out/$1.mp4"
}
mk warn10 0x2e7d32 "小朋友，还有十分钟，电视就要休息啦。"
mk warn5 0xef6c00 "还有五分钟，看完这一集，我们就和电视说再见吧。"
mk end 0x283593 "今天的电视时间结束啦！电视要睡觉了，我们去玩玩具、看绘本吧！"

adb connect "$BOX" >/dev/null
adb -s "$BOX" shell mkdir -p /sdcard/tvquota
for f in warn10 warn5 end; do
	adb -s "$BOX" push "$out/$f.mp4" /sdcard/tvquota/ >/dev/null
	printf '%s %ss\n' "$f" "$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$out/$f.mp4")"
done
rm -rf "$out"
