"""Guard against App Store Connect ITMS-90474 for universal iOS builds."""
from pathlib import Path
import plistlib
import unittest

ROOT = Path(__file__).resolve().parents[2]
ALL_IPAD_ORIENTATIONS = {
    "UIInterfaceOrientationPortrait",
    "UIInterfaceOrientationPortraitUpsideDown",
    "UIInterfaceOrientationLandscapeLeft",
    "UIInterfaceOrientationLandscapeRight",
}


class IOSOrientationTests(unittest.TestCase):
    def test_ipad_multitasking_has_every_required_orientation(self):
        ios = plistlib.loads((ROOT / "Config/iOS-Info.plist").read_bytes())
        self.assertEqual(set(ios["UISupportedInterfaceOrientations~ipad"]), ALL_IPAD_ORIENTATIONS)
        self.assertEqual(len(ios["UISupportedInterfaceOrientations~ipad"]), 4)
        self.assertFalse(ios.get("UIRequiresFullScreen", False))

    def test_iphone_orientations_are_not_changed_by_ipad_fix(self):
        ios = plistlib.loads((ROOT / "Config/iOS-Info.plist").read_bytes())
        self.assertEqual(ios["UISupportedInterfaceOrientations"], [
            "UIInterfaceOrientationPortrait",
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight",
        ])

    def test_universal_target_remains_iphone_and_ipad(self):
        spec = (ROOT / "project.yml").read_text()
        ios_target = spec.split("  SpyderRootIOS:", 1)[1].split("  SpyderRootMac:", 1)[0]
        self.assertIn("TARGETED_DEVICE_FAMILY: '1,2'", ios_target)


if __name__ == "__main__":
    unittest.main()
