#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Move the focused window to the other Surface Duo screen (phoc keybinding move-to-monitor-left/right =
Super+Shift+Left/Right), sent through a short-lived uinput keyboard. Needs /dev/uinput access (group input, rule
79-duo-uinput.rules).
usage: duo-move-window.py [left|right|swap]   (swap = right, then left if nothing moved is not detectable -> we
       send right then left is wrong; 'swap' sends right on even calls and left on odd ones via a state file)"""
import os, sys, time
from evdev import UInput, ecodes as e

def press(ui, keys):
    for k in keys: ui.write(e.EV_KEY, k, 1)
    ui.syn(); time.sleep(0.03)
    for k in reversed(keys): ui.write(e.EV_KEY, k, 0)
    ui.syn()

def main():
    d = sys.argv[1] if len(sys.argv) > 1 else 'swap'
    if d == 'swap':
        st = os.path.join(os.environ.get('XDG_RUNTIME_DIR', '/tmp'), 'duo-move-window.side')
        try: last = open(st).read().strip()
        except OSError: last = 'left'
        d = 'right' if last == 'left' else 'left'
        try: open(st, 'w').write(d)
        except OSError: pass
    arrow = e.KEY_RIGHT if d == 'right' else e.KEY_LEFT
    keys = [e.KEY_LEFTMETA, e.KEY_LEFTSHIFT, arrow]
    ui = UInput({e.EV_KEY: keys}, name='duo-move-window', vendor=0x045e, product=0x0c99)
    time.sleep(0.4)   # let the compositor pick up the new keyboard before the first key
    press(ui, keys)
    time.sleep(0.1); ui.close()
    print('moved', d)

main()
