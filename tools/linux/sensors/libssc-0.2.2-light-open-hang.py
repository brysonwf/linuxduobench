#!/usr/bin/env python3
"""Fix libssc 0.2.2's light-sensor open hang (Surface Duo, postmarketOS v25.06; found 2026-11-07).

ssc_sensor_light_open_sync() waits on light_running_cond until light_thread_running is TRUE - but that flag is set
only in the MEASUREMENT handler. The Duo's TXC PA22A ambient-light sensor is on-change: in a steady (dark) room it sends
its config message (768) and no measurement, so open_sync blocks forever. iio-sensor-proxy calls it on its main
thread when Phosh claims the light sensor at login -> the proxy's main loop freezes (no auto-rotate, no D-Bus answers).
gdb: Thread 1 g_cond_wait <- ssc_sensor_light_open_sync <- ... <- g_main_loop_run.

Fix: declare the report thread running from an idle callback on the thread's own main loop (fires once that loop
runs), instead of on the first measurement. libssc 0.4.x restructured this code (not affected).
usage: python3 -I libssc-0.2.2-light-open-hang.py <libssc-0.2.2 source dir>   (idempotent)"""
import sys

p = sys.argv[1] + "/src/libssc-sensor-light.c"
s = open(p, encoding="utf-8").read()
if "duo_light_thread_started" in s:
    print("already patched"); sys.exit(0)

anchor = "static gpointer\nreport_receiver_thread (gpointer user_data)\n"
if anchor not in s:
    sys.exit("report_receiver_thread not found - not libssc 0.2.2?")
helper = '''/* Surface Duo patch: the thread is "running" once its main loop runs, not only after a first measurement
 * (on-change light sensors may never report in a steady room -> open_sync blocked forever). */
static gboolean
duo_light_thread_started (gpointer user_data)
{
	g_mutex_lock (&light_running_mutex);
	light_thread_running = TRUE;
	g_cond_signal (&light_running_cond);
	g_mutex_unlock (&light_running_mutex);
	return G_SOURCE_REMOVE;
}

'''
s = s.replace(anchor, helper + anchor, 1)

run = "\tpriv->loop = g_main_loop_new (priv->context, TRUE);\n\tg_main_loop_run (priv->loop);\n"
if run not in s:
    sys.exit("loop start not found")
idle = ("\tpriv->loop = g_main_loop_new (priv->context, TRUE);\n"
        "\t{ GSource *src = g_idle_source_new (); g_source_set_callback (src, duo_light_thread_started, NULL, NULL);\n"
        "\t  g_source_attach (src, priv->context); g_source_unref (src); }\n"
        "\tg_main_loop_run (priv->loop);\n")
s = s.replace(run, idle, 1)
open(p, "w", encoding="utf-8").write(s)
print("patched: light report thread declared running at loop start")
