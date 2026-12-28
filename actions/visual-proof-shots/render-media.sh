#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${VISUAL_PROOF_OUT_DIR:-visual-proof-shots}"
GIF_FRAME_SECONDS="${VISUAL_PROOF_GIF_SECONDS:-3}"
GIF_WIDTH=960
GIF_HEIGHT=600
MAX_STILL_SECONDS=1.5
VIDEO_FPS=25

log() {
	echo "[visual-proof:media] $*"
}

err() {
	echo "[visual-proof:media] $*" >&2
}

largest_recording() {
	node -e '
	const fs = require("fs");
	const path = require("path");
	const dir = process.argv[1];
	if (!fs.existsSync(dir)) process.exit(0);
	const files = fs.readdirSync(dir)
		.filter((f) => f.endsWith(".webm"))
		.map((f) => { const p = path.join(dir, f); return { p, size: fs.statSync(p).size }; })
		.sort((a, b) => b.size - a.size);
	if (files.length) process.stdout.write(files[0].p);
	' "${OUT_DIR}/video-raw"
}

render_video() {
	local raw="${OUT_DIR}/visual-proof-raw.webm"
	local target="${OUT_DIR}/visual-proof.mp4"
	local encode=(-an -c:v libx264 -pix_fmt yuv420p -movflags +faststart "$target")
	# Shortens agent thinking time but keeps each step on screen long enough to read.
	local cap_stills="mpdecimate=hi=64*12:lo=64*5:frac=0.33,setpts='if(eq(N,0),0,PREV_OUTPTS+min(PTS-PREV_INPTS,${MAX_STILL_SECONDS}/TB))',fps=${VIDEO_FPS}"

	if ffmpeg -v error -y -i "$raw" -vf "$cap_stills" "${encode[@]}"; then
		log "step=mp4 ok"
		return 0
	fi
	err "step=mp4 trim failed; falling back to plain transcode"
	if ! ffmpeg -v error -y -i "$raw" "${encode[@]}"; then
		rm -f "$target"
		err "step=mp4 failed"
	fi
}

render_gif() {
	local target="${OUT_DIR}/visual-proof.gif"
	local frames_dir="$1"
	local list="${frames_dir}/list.txt"
	local count=0 frame="" png

	# Screenshots can differ in size, and ffmpeg fails when the size changes inside one palette graph.
	while IFS= read -r -d '' png; do
		count=$((count + 1))
		frame="${frames_dir}/$(printf '%03d' "$count").png"
		ffmpeg -nostdin -v error -y -i "$png" \
			-vf "scale='min(${GIF_WIDTH},iw)':'min(${GIF_HEIGHT},ih)':force_original_aspect_ratio=decrease:flags=lanczos,pad=${GIF_WIDTH}:${GIF_HEIGHT}:(ow-iw)/2:(oh-ih)/2,format=rgb24" \
			-frames:v 1 -update 1 "$frame" || return 1
		printf "file '%s'\nduration %s\n" "$frame" "$GIF_FRAME_SECONDS" >> "$list"
	done < <(find "$OUT_DIR" -maxdepth 1 -type f -name '*.png' -print0 | sort -z)

	if [[ "$count" -eq 0 ]]; then
		log "step=gif no screenshots"
		return 0
	fi
	printf "file '%s'\n" "$frame" >> "$list"

	ffmpeg -v error -y -f concat -safe 0 -i "$list" \
		-lavfi "fps=1,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=3" \
		-loop 0 -t "$((count * GIF_FRAME_SECONDS))" "$target" || return 1
	log "step=gif ok"
}

if ! command -v ffmpeg >/dev/null 2>&1; then
	err "step=skip ffmpeg is not available"
	exit 0
fi

RAW_VIDEO=$(largest_recording)
if [[ -n "$RAW_VIDEO" ]]; then
	cp "$RAW_VIDEO" "${OUT_DIR}/visual-proof-raw.webm"
	render_video
else
	log "step=video no raw webm found in ${OUT_DIR}/video-raw"
fi

FRAMES_DIR=$(mktemp -d /tmp/vp-frames-XXXXXX)
trap 'rm -rf "$FRAMES_DIR"' EXIT
if ! render_gif "$FRAMES_DIR"; then
	rm -f "${OUT_DIR}/visual-proof.gif"
	err "step=gif failed (continuing without gif)"
fi
