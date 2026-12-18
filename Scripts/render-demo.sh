#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
frames=Tests/output/editor-frames
work="$frames/Walkthrough"
# The two versions share the same opening. Match the paused player at 9s
# to the edited export, then let the last three skins play at normal speed.
ffmpeg -v error -y -i Mockups/Click-Zoom.mp4 -i "$work/Edit.mp4" -i "$frames/Edited.mp4" \
    -f f32le -ar 48000 -ac 1 -i "$work/Chimes.f32" -filter_complex \
    '[0:v]trim=end_frame=540,setpts=PTS-STARTPTS,setsar=1[a];[1:v]setsar=1[b];[2:v]trim=start_frame=540:end_frame=720,setpts=PTS-STARTPTS,setsar=1[c];[a][b][c]concat=n=3:v=1:a=0[v]' \
    -map '[v]' -map 3:a -c:v libx264 -threads 4 -preset veryfast -crf 15 -pix_fmt yuv420p \
    -colorspace bt709 -color_primaries bt709 -color_trc bt709 -r 60 -c:a aac -b:a 192k \
    -af 'pan=stereo|c0=c0|c1=c0' -movflags +faststart "$work/FastTime-with-Edit.mp4"
ffprobe -v error -show_entries stream=codec_name,width,height,nb_frames,duration,avg_frame_rate -of compact "$work/FastTime-with-Edit.mp4"
