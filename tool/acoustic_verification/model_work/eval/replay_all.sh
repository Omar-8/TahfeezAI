#!/bin/bash
# Replays every kept owner session (results/<pack>_app.*, bench_run.py with
# STREAM_CFG) through the app's pipeline and writes, per session, the words
# flagged: <out>/<session>.txt — to compare verdicts before / after a change.
#   tool/acoustic_verification/model_work/eval/replay_all.sh <out dir>
shopt -s nullglob
out=$1; mkdir -p "$out"
R=tool/acoustic_verification/model_work/artifacts/results
for p in owner1102 owner1102b owner1102c owner1102d owner1102e owner1102f \
    owner1102g owner1103 owner1107 owner1114 owner1205 owner1205b; do
  REPLAY_TAG=${p}_app flutter test \
    tool/acoustic_verification/replay/session_replay_test.dart >/dev/null 2>&1 \
    || echo "$p: replay failed"
  for j in $R/replay_${p}_app/*.json; do
    case $j in *.early.json|*.latency.json) continue;; esac
    python3 - "$j" > "$out/$(basename "$j" .json).txt" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print('counts', d['counts'])
for w in sorted(d['words'], key=lambda w: w['word']):
    if w['type'] not in ('correct',):
        print(w['word'], w['type'], ' | '.join(w['errors']))
PY
  done
done
