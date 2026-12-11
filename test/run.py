#!/usr/bin/env python3
"""A játék futtatása a natív emulátorban (az Ep128web emulátormagjával), képernyőképekkel.
  python3 test/run.py --roms ep128emu_roms-2.0.11.bin --secs 30 --shots 5,10 [--press "8:19,9:46"]
A PRESS: "másodperc:kód" párok (az ep128emu billentyűkódjai, hexában), a betöltés kezdetétől.
Az emulátort a test/build_emu.py fordítja (az Ep128web kell mellé: ../Ep128web)."""
import argparse, os, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import build_emu  # noqa: E402

ap = argparse.ArgumentParser()
ap.add_argument("--roms", required=True)
ap.add_argument("--ep128web", default=os.path.join(ROOT, "..", "Ep128web"))
ap.add_argument("--obj", default=os.path.join(ROOT, "build", "emu"))
ap.add_argument("--secs", type=float, default=20)
ap.add_argument("--shots", default="")
ap.add_argument("--press", default="")
ap.add_argument("--out", default=os.path.join(ROOT, "build", "shots"))
ap.add_argument("--machine", default="tvc64-12")
ap.add_argument("--wav")
ap.add_argument("--dump")
a = ap.parse_args()

exe = os.path.join(a.obj, "harness")
if not os.path.exists(exe):
    exe = build_emu.build(os.path.abspath(a.ep128web), os.path.abspath(a.obj))
os.makedirs("/files", exist_ok=True)
shutil.copy(os.path.join(ROOT, "build", "NONOGRAM2026.CAS"), "/files/NONOGRAM2026.CAS")
os.makedirs(a.out, exist_ok=True)
for f in os.listdir(a.out):
    os.remove(os.path.join(a.out, f))
env = dict(os.environ, MACHINE=a.machine, SHOTS=a.shots, SHOTDIR=a.out, PRESS=a.press)
if a.wav:
    env["WAV"] = a.wav
if a.dump:
    env["DUMP"] = a.dump
r = subprocess.run([exe, os.path.abspath(a.roms), "nonogram2026", str(a.secs)], env=env,
                   stdout=subprocess.PIPE, text=True)
sys.stdout.write(r.stdout)
from PIL import Image
for f in sorted(os.listdir(a.out)):
    if f.endswith(".ppm"):
        p = os.path.join(a.out, f)
        im = Image.open(p)
        im.resize((im.width, im.height * 2), Image.NEAREST).save(p[:-4] + ".png")
        os.remove(p)
sys.exit(r.returncode)
