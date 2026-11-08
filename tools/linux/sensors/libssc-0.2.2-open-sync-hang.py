#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Fix libssc 0.2.2's open_sync hang, all five sensors (Surface Duo, postmarketOS v25.06, 2026-11-07).

ssc_sensor_<name>_open_sync() waits on <name>_running_cond until <name>_thread_running is TRUE - but that flag is set
only in the MEASUREMENT handler. If the first report never comes (the Duo's TXC PA22A light/proximity sensor is
on-change: steady room / nothing near = no report) or is late, open_sync blocks forever. iio-sensor-proxy calls it on
its main thread -> the proxy's main loop freezes (no auto-rotate, no D-Bus answers). Found step by step with gdb:
  1. light only in the proxy: Thread 1 g_cond_wait <- ssc_sensor_light_open_sync
  2. light fixed: main thread in futex wait, 3 report-receiver threads (proximity's never started)
  3. light + proximity fixed: g_cond_wait <- ssc_sensor_compass_open_sync (4 receivers up, compass still waiting)
Every sensor has the same pattern, so all five get the fix.

Fix: declare the report thread running from an idle callback on the thread's own main loop (it fires once that loop
runs), instead of on the first measurement. libssc 0.4.x restructured this code (not affected).
usage: python3 -I libssc-0.2.2-open-sync-hang.py <libssc-0.2.2 source dir>   (idempotent)"""
import sys

for name in ("accelerometer", "compass", "magnetometer", "light", "proximity"):
    p = sys.argv[1] + "/src/libssc-sensor-%s.c" % name
    s = open(p, encoding="utf-8").read()
    fn = "duo_%s_thread_started" % name
    if fn in s:
        print("%s: already patched" % name); continue
    anchor = "static gpointer\nreport_receiver_thread (gpointer user_data)\n"
    if anchor not in s:
        sys.exit("%s: report_receiver_thread not found - not libssc 0.2.2?" % name)
    helper = ("/* Surface Duo patch: the thread is \"running\" once its main loop runs, not only after a first measurement\n"
              " * (an on-change or late sensor may not report for a long time -> open_sync blocked forever). */\n"
              "static gboolean\n%s (gpointer user_data)\n{\n"
              "\tg_mutex_lock (&%s_running_mutex);\n\t%s_thread_running = TRUE;\n"
              "\tg_cond_signal (&%s_running_cond);\n\tg_mutex_unlock (&%s_running_mutex);\n"
              "\treturn G_SOURCE_REMOVE;\n}\n\n") % (fn, name, name, name, name)
    s = s.replace(anchor, helper + anchor, 1)
    run = "\tpriv->loop = g_main_loop_new (priv->context, TRUE);\n\tg_main_loop_run (priv->loop);\n"
    if s.count(run) != 1:
        sys.exit("%s: loop start not found" % name)
    idle = ("\tpriv->loop = g_main_loop_new (priv->context, TRUE);\n"
            "\t{ GSource *src = g_idle_source_new (); g_source_set_callback (src, %s, NULL, NULL);\n"
            "\t  g_source_attach (src, priv->context); g_source_unref (src); }\n"
            "\tg_main_loop_run (priv->loop);\n") % fn
    s = s.replace(run, idle, 1)
    open(p, "w", encoding="utf-8").write(s)
    print("%s: report thread declared running at loop start" % name)
