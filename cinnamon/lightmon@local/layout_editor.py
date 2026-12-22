"""Einstellungen „was wohin“: Vorlagen zum Anklicken, darunter die Tabelle zum Anpassen.

Cinnamon lädt diese Datei im Einstellungsfenster (Typ "custom" in settings-schema.json).
Die Vorlagen stehen im Schema, die Anordnung im Feld "items".
"""
import gettext
import os

import gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gio, Gtk
from JsonSettingsWidgets import SettingsWidget

APPLET_DIR = os.path.dirname(os.path.abspath(__file__))
LOCALE_DIR = os.path.normpath(os.path.join(APPLET_DIR, "..", "..", "..", "locale"))
_ = gettext.translation("lightmon@local", LOCALE_DIR, fallback=True).gettext

BAR = '<span foreground="#3daee9">▌</span>'
METERS = {"cpu": "CPU 23%", "mem": "RAM 51%"}
SAMPLES = {"temp": "62°", "net": "↓1 ↑0", "watts": "8 W"}


def preset_title(name):
    return {"standard": _("Standard"), "compact": _("Compact"), "text": _("Text only"), "all": _("Everything")}[name]


def item_title(key):
    return {
        "power": _("Power profile"), "cpu": "CPU", "mem": "RAM", "temp": _("CPU temperature"),
        "net": _("Network ↓/↑"), "watts": _("Power draw on battery"), "procs": _("Top 10 processes"),
        "fans": _("Fans (CoolerControl)"),
    }[key]


def copy_items(items):
    return [dict(item) for item in items]


class LayoutEditor(SettingsWidget):
    def __init__(self, info, key, settings):
        super().__init__()
        self.set_orientation(Gtk.Orientation.VERTICAL)
        self.set_spacing(10)
        self.settings = settings
        self.presets = info["presets"]
        self.updating = False

        cards = Gtk.Grid(column_spacing=6, row_spacing=6, column_homogeneous=True)
        self.cards = {}
        for i, preset in enumerate(self.presets):
            card = Gtk.ToggleButton()
            card.add(self._preview(preset))
            card.connect("clicked", self._on_preset, preset)
            self.cards[preset["name"]] = card
            cards.attach(card, i % 2, i // 2, 1, 1)
        self.pack_start(cards, False, False, 0)

        self.grid = Gtk.Grid(column_spacing=18, row_spacing=2)
        self.pack_start(self.grid, False, False, 0)
        for column, text in enumerate((_("Value"), _("Panel"), _("Popup"), _("Order"))):
            label = Gtk.Label(label=text, xalign=0 if column == 0 else 0.5, hexpand=column == 0)
            label.get_style_context().add_class("dim-label")
            self.grid.attach(label, column, 0, 1, 1)
        self.rows = [self._create_row(i) for i in range(len(self.presets[0]["items"]))]

        for name in ("items", "showBars", "compact"):
            settings.listen(name, lambda *args: self._refresh())
        self._refresh()
        self.show_all()

    def _items(self):
        # leer direkt nach dem Zurücksetzen, bis das Applet die Anordnung wieder einträgt
        return copy_items(self.settings.get_value("items") or self.presets[0]["items"])

    def _preview(self, preset):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4, margin=4)
        box.pack_start(Gtk.Label(label=preset_title(preset["name"]), xalign=0), False, False, 0)
        line = Gtk.Box(spacing=6)
        for item in preset["items"]:
            if not item["panel"]:
                continue
            key = item["key"]
            if key == "power":
                icon = Gio.icon_new_for_string(os.path.join(APPLET_DIR, "icons", "power-saver-symbolic.svg"))
                line.pack_start(Gtk.Image.new_from_gicon(icon, Gtk.IconSize.MENU), False, False, 0)
                continue
            text = SAMPLES.get(key, "")
            if key in METERS:
                text = (BAR if preset["bars"] else "") + ("" if preset["compact"] else METERS[key])
            label = Gtk.Label()
            label.set_markup("<small>" + text + "</small>")
            line.pack_start(label, False, False, 0)
        box.pack_start(line, False, False, 0)
        return box

    def _create_row(self, index):
        row = {"title": Gtk.Label(xalign=0, hexpand=True)}
        self.grid.attach(row["title"], 0, index + 1, 1, 1)
        for column, place in enumerate(("panel", "popup"), 1):
            check = Gtk.CheckButton(halign=Gtk.Align.CENTER)
            check.connect("toggled", self._on_toggled, index, place)
            self.grid.attach(check, column, index + 1, 1, 1)
            row[place] = check
        arrows = Gtk.Box(halign=Gtk.Align.CENTER)
        for name, icon, text, step in (("up", "go-up-symbolic", _("Move up"), -1), ("down", "go-down-symbolic", _("Move down"), 1)):
            button = Gtk.Button.new_from_icon_name(icon, Gtk.IconSize.MENU)
            button.set_relief(Gtk.ReliefStyle.NONE)
            button.set_tooltip_text(text)
            button.connect("clicked", self._on_move, index, step)
            arrows.pack_start(button, False, False, 0)
            row[name] = button
        self.grid.attach(arrows, 3, index + 1, 1, 1)
        return row

    def _refresh(self):
        items = self._items()
        self.updating = True
        for i, (row, item) in enumerate(zip(self.rows, items)):
            # die Prozessliste gibt es nur im Popup und dort immer unten
            movable = item["key"] != "procs"
            row["title"].set_text(item_title(item["key"]))
            row["panel"].set_active(item["panel"])
            row["popup"].set_active(item["popup"])
            # Lüfter und Prozessliste gibt es nur im Popup
            panel = item["key"] not in ("fans", "procs")
            row["panel"].set_opacity(1 if panel else 0)
            row["panel"].set_sensitive(panel)
            row["up"].set_sensitive(movable and i > 0)
            row["down"].set_sensitive(movable and i < len(items) - 2)
            row["up"].set_opacity(1 if movable else 0)
            row["down"].set_opacity(1 if movable else 0)
        bars, compact = self.settings.get_value("showBars"), self.settings.get_value("compact")
        for preset in self.presets:
            active = preset["items"] == items and preset["bars"] == bars and preset["compact"] == compact
            self.cards[preset["name"]].set_active(active)
        self.updating = False

    def _on_toggled(self, check, index, place):
        if self.updating:
            return
        items = self._items()
        items[index][place] = check.get_active()
        self.settings.set_value("items", items)

    def _on_move(self, button, index, step):
        items = self._items()
        items[index], items[index + step] = items[index + step], items[index]
        self.settings.set_value("items", items)

    def _on_preset(self, card, preset):
        if self.updating:
            return
        self.settings.set_value("items", copy_items(preset["items"]))
        self.settings.set_value("showBars", preset["bars"])
        self.settings.set_value("compact", preset["compact"])
        # auch bei einem Klick auf die schon aktive Vorlage bleibt sie markiert
        self._refresh()
