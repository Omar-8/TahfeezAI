"""Top classes per frame of a results pack: python3 eval/frames_at.py <tag> <from> <to> [case]"""
import json, sys
import numpy as np
v = json.load(open('../../../assets/models/quran_acoustic.json'))['vocabulary']; v[0] = '_'
tag, a, b = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
case = int(sys.argv[4]) if len(sys.argv) > 4 else 0
m = json.load(open(f'artifacts/results/{tag}.json'))[case]['main']
lp = np.fromfile(f'artifacts/results/{tag}.f32', '<f4')[m['offset']:m['offset'] + m['frames'] * 43].reshape(-1, 43)
for t in range(a, min(b, len(lp))):
    p = np.exp(lp[t]); top = np.argsort(-p)[:3]
    print(t, f'{t*0.04:.2f}s', '  '.join(f'{v[i]}:{p[i]:.2f}' for i in top))
