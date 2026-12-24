"""验证正式版和独立调试包的快捷方式目标及菜单内容。"""

from pathlib import Path
import unittest
from xml.etree import ElementTree


SRC = Path(__file__).resolve().parents[1] / "android/app/src"
ANDROID = "{http://schemas.android.com/apk/res/android}"
PACKAGE = "cn.yunmoan.thmr.thmr_app"


class AndroidShortcutsTest(unittest.TestCase):
    def test_shortcut_targets_and_actions(self):
        menus = []
        for variant, package in (("main", PACKAGE), ("debug", PACKAGE + ".debug")):
            with self.subTest(variant=variant):
                menu = ElementTree.parse(SRC / variant / "res/xml/shortcuts.xml")
                entries = []
                for shortcut in menu.findall("shortcut"):
                    action = shortcut.attrib[ANDROID + "shortcutId"]
                    intent = shortcut.find("intent")
                    # 真机将 targetPackage 的资源引用读为字面量 @数字。
                    self.assertEqual(intent.attrib[ANDROID + "targetPackage"], package)
                    self.assertEqual(intent.attrib[ANDROID + "targetClass"],
                                     PACKAGE + ".HomeShortcutActivity")
                    self.assertEqual(intent.attrib[ANDROID + "action"], "thmr.home." + action)
                    entries.append(shortcut.attrib)
                self.assertEqual([entry[ANDROID + "shortcutId"] for entry in entries],
                                 ["play", "library", "collections", "account"])
                menus.append(entries)
        self.assertEqual(menus[0], menus[1])


if __name__ == "__main__":
    unittest.main()
