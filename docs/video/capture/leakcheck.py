"""leakcheck.py FRAME.rgba W H X0 Y0 X1 Y1 [...]: count opaque pixels outside the allowed rectangles.
Exit 0 when there are fewer than 400 (a cursor), else 1. Reads a raw RGBA frame; prints counts only."""
import sys
path, w, h = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
rects = [tuple(int(v) for v in sys.argv[i:i + 4]) for i in range(4, len(sys.argv), 4)]
data = open(path, 'rb').read()
bad = 0
for y in range(0, h, 2):
    row = y * w * 4
    for x in range(0, w, 2):
        if data[row + x * 4 + 3] > 40 and not any(a <= x < c and b <= y < d for a, b, c, d in rects):
            bad += 1
print("opaque outside:", bad * 4)
sys.exit(0 if bad * 4 < 400 else 1)
