#!/bin/sh
# 在 Mac 上生成提醒图片和语音并推到盒子：sh make-clips.sh [盒子地址]
set -e
BOX=${1:-192.168.6.196:5555}
out=$(mktemp -d)

mk() { # 文件名 背景色 语音（孩子不识字，画面只用颜色区分）
	say -v Tingting -r 160 -o "$out/$1.aiff" "$3"
	ffmpeg -loglevel error -y -f lavfi -i "color=c=$2:s=1920x1080" -frames:v 1 "$out/$1.png"
	# 直接写声卡不受系统音量控制；+3dB 后峰值约 -3dB，再大会爆音
	ffmpeg -loglevel error -y -i "$out/$1.aiff" -af "volume=3dB" -ar 48000 -ac 2 -c:a pcm_s16le "$out/$1.wav"
}
mk warn10 0x2e7d32 "小朋友，还有十分钟，电视就要休息啦。"
mk warn5 0xef6c00 "还有五分钟，看完这一集，我们就和电视说再见吧。"
mk rest 0x0277bd "小眼睛累啦，我们休息一下吧！看看远远的地方，眨眨眼睛，一会儿再接着看。"
mk end 0x283593 "今天的电视时间结束啦！电视要睡觉了，我们去玩玩具、看绘本吧！"

adb connect "$BOX" >/dev/null
adb -s "$BOX" shell mkdir -p /sdcard/tvquota
for f in warn10 warn5 rest end; do
	adb -s "$BOX" push "$out/$f.png" "$out/$f.wav" /sdcard/tvquota/ >/dev/null
	printf '%s %ss\n' "$f" "$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$out/$f.wav")"
done
rm -rf "$out"
