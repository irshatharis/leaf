# Writes Tools/dmg/DS_Store, the Finder window of Leaf's disk image (Tools/release.sh): Leaf on the left, Applications on
# the right, big icons and no toolbar, to drag one onto the other. Only for changing that window; the release doesn't
# run it. Needs the ds_store package: python3 -m venv /tmp/v && /tmp/v/bin/pip install ds_store && /tmp/v/bin/python Tools/dmg/layout.py
import os
from ds_store import DSStore

path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "DS_Store")
if os.path.exists(path):
    os.remove(path)
with DSStore.open(path, "w+") as store:
    store["."]["bwsp"] = {
        "WindowBounds": "{{200, 200}, {540, 360}}",
        "ShowToolbar": False, "ShowStatusBar": False, "ShowPathbar": False, "ShowSidebar": False, "ShowTabView": False,
        "ContainerShowSidebar": False, "PreviewPaneVisibility": False,
    }
    store["."]["icvp"] = {
        "viewOptionsVersion": 1, "backgroundType": 0, "arrangeBy": "none", "iconSize": 128.0, "textSize": 13.0,
        "labelOnBottom": True, "showIconPreview": True, "showItemInfo": False,
        "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0, "scrollPositionX": 0.0, "scrollPositionY": 0.0,
    }
    store["."]["vSrn"] = ("long", 1)
    store["."]["icvl"] = ("type", b"icnv")
    store["Leaf.app"]["Iloc"] = (140, 160)
    store["Applications"]["Iloc"] = (400, 160)
