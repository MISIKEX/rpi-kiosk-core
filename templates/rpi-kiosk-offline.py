#!/usr/bin/env python3
import os
from pathlib import Path

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import GLib, Gtk, GtkLayerShell


IMAGE = Path("/usr/local/share/rpi-kiosk/kiosk-halozatikapcsolat.jpg")
STATE_DIR = Path(os.environ.get("RPI_KIOSK_WATCHDOG_STATE_DIR", "/run/rpi-kiosk-watchdog"))


def main():
    if not GtkLayerShell.is_supported():
        raise SystemExit("Az offline képernyőhöz Wayland layer shell szükséges.")
    if not IMAGE.is_file():
        raise SystemExit(f"Hiányzik az offline kép: {IMAGE}")

    window = Gtk.Window()
    window.set_name("rpi-kiosk-offline")
    GtkLayerShell.init_for_window(window)
    GtkLayerShell.set_layer(window, GtkLayerShell.Layer.OVERLAY)
    GtkLayerShell.set_keyboard_mode(window, GtkLayerShell.KeyboardMode.NONE)
    GtkLayerShell.set_exclusive_zone(window, -1)
    for edge in (GtkLayerShell.Edge.TOP, GtkLayerShell.Edge.BOTTOM,
                 GtkLayerShell.Edge.LEFT, GtkLayerShell.Edge.RIGHT):
        GtkLayerShell.set_anchor(window, edge, True)

    style = Gtk.CssProvider()
    style.load_from_data(f"""
        #rpi-kiosk-offline {{
            background-color: black;
            background-image: url("{IMAGE.as_uri()}");
            background-size: contain;
            background-position: center;
            background-repeat: no-repeat;
        }}
    """.encode())
    window.get_style_context().add_provider(style, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

    def update_visibility():
        ready = (STATE_DIR / "network-ready").is_file() and (STATE_DIR / "site-ready").is_file()
        window.set_visible(not ready)
        return GLib.SOURCE_CONTINUE

    update_visibility()
    GLib.timeout_add_seconds(1, update_visibility)
    Gtk.main()


if __name__ == "__main__":
    main()
