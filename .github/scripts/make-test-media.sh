#!/bin/bash
# The clips the tests use, made with ffmpeg (nothing filmed): iPhone tests and the native Mac tests share them.
# Run from the repo folder, writes into testmedia/.
set -e
mkdir -p testmedia
ffmpeg -loglevel error -f lavfi -i "color=c=red:s=180x320:r=30:d=2" -f lavfi -i "sine=frequency=440:duration=2" -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest testmedia/test-red.mp4
# Full HD clips for HSLSpeedTests: SDR, and HEVC 10 bit HLG like iPhone HDR video
ffmpeg -loglevel error -f lavfi -i "testsrc2=s=1080x1920:r=30:d=2" -c:v libx264 -pix_fmt yuv420p testmedia/test-hd.mp4
ffmpeg -loglevel error -f lavfi -i "testsrc2=s=1080x1920:r=30:d=2" -vf "format=yuv420p10le" -c:v libx265 -pix_fmt yuv420p10le -tag:v hvc1 -x265-params "log-level=error:colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc" -color_primaries bt2020 -color_trc arib-std-b67 -colorspace bt2020nc testmedia/test-hlg.mov
ffmpeg -loglevel error -f lavfi -i "color=c=blue:s=180x320:r=30:d=2" -f lavfi -i "sine=frequency=660:duration=2" -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest testmedia/test-blue.mp4
# 4 s that beeps at 1.0 s and 3.0 s (sound timing around slowed clips)
ffmpeg -loglevel error -f lavfi -i "color=c=gray:s=180x320:r=30:d=4" -f lavfi -i "sine=frequency=1000:duration=4" -af "volume='if(between(t,1,1.1)+between(t,3,3.1),0.8,0)':eval=frame" -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest testmedia/test-beeps.mp4
# 8 gray steps and 4 color bars, tagged Rec. 709 like iPhone SDR video (ColorRoundTripTests)
TAGS="setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709:range=tv"
X264="colorprim=bt709:transfer=bt709:colormatrix=bt709"
ffmpeg -loglevel error -f lavfi -i "color=c=black:s=180x320:r=30:d=2" -vf "format=yuv420p,geq=lum='16+floor(Y/40)*31':cb=128:cr=128,$TAGS" -c:v libx264 -crf 2 -pix_fmt yuv420p -x264-params "$X264" testmedia/test-ramp.mp4
ffmpeg -loglevel error -f lavfi -i "color=c=black:s=180x320:r=30:d=2" -vf "format=gbrp,geq=r='if(lt(Y,80),200,if(lt(Y,160),40,if(lt(Y,240),60,220)))':g='if(lt(Y,80),40,if(lt(Y,160),180,if(lt(Y,240),70,170)))':b='if(lt(Y,80),30,if(lt(Y,160),60,if(lt(Y,240),200,140)))',scale=out_color_matrix=bt709:out_range=tv,format=yuv420p,$TAGS" -c:v libx264 -crf 2 -x264-params "$X264" testmedia/test-colors.mp4
for f in test-ramp test-colors; do ffprobe -v error -show_entries stream=pix_fmt,color_range,color_space,color_transfer,color_primaries -of csv=p=0 testmedia/$f.mp4; done
# old camera formats for the importer (LegacyImportTests)
bash .github/scripts/make-legacy-media.sh testmedia
