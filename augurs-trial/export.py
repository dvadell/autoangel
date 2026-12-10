#!/usr/bin/env python3
"""Write the demo datasets as JSON for the augurs trial: export.py OUT_DIR"""
import json, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts", "demo"))
import demo

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
for key, fn in demo.DATASETS.items():
    name, points, train, truth = fn()
    step = points[1][0] - points[0][0]
    with open(os.path.join(out, key + ".json"), "w") as h:
        json.dump({"name": name, "step_ms": step, "train": train, "points": points, "truth": truth}, h)
    print(key, len(points), "points, train", train, "truth", len(truth))
