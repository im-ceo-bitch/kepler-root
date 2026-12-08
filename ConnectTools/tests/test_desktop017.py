import unittest, tempfile, json
from pathlib import Path
from unittest.mock import patch
import desktop_engine as e

class DesktopTests(unittest.TestCase):
    def test_reference_pit(self):
        raw=(e.RES/'reference.pit').read_bytes()
        sizes={'DTB':8388608,'DTBO':8388608,'BOOT':57671680,'RECOVERY':68149248,'SYSTEM':4613734400}
        self.assertEqual(e.pf.pit_units(raw,{k:{'bytes':v} for k,v in sizes.items()})['block_bytes'],4096)
    def test_reject_unknown_zip(self):
        with tempfile.TemporaryDirectory() as t:
            p=Path(t)/'unknown.zip';p.write_bytes(b'unknown')
            with self.assertRaisesRegex(ValueError,'не включён'):e.approved(p)
    def test_reject_wrong_ack_before_usb(self):
        with patch.object(e.installer,'single_samsung') as usb:
            with self.assertRaises(ValueError):e.flash(Path('/not-real'),'no')
            usb.assert_not_called()
    def test_registry_pins_contract(self):
        for h,x in e.read_json(e.RES/'approved-builds.json').items():
            self.assertRegex(h,'^[a-f0-9]{64}$');self.assertEqual(x['contract']['boot'],x['boot']);self.assertEqual(x['contract']['rootfs'],x['rootfs']);self.assertIs(x['contract']['flash_allowed'],False)
    def test_pending_blocks_preparation(self):
        from contextlib import nullcontext
        with tempfile.TemporaryDirectory() as t:
            p=Path(t)/'pending.json';p.touch()
            with patch.object(e.installer,'exclusive',nullcontext),patch.object(e.guard,'pending',return_value=p),patch.object(e,'adb_path') as adb:
                with self.assertRaises(ValueError):e.prepare(Path('bad.zip'))
                adb.assert_not_called()
    def test_pending_blocks_close_failed_write(self):
        from contextlib import nullcontext
        with tempfile.TemporaryDirectory() as t:
            p=Path(t)/'pending.json';p.write_text(json.dumps({'status':'WRITE_STARTED_BOOT_UNVERIFIED'}))
            with patch.object(e.installer,'exclusive',nullcontext),patch.object(e.guard,'pending',return_value=p),patch.object(e.guard,'close') as close:
                with self.assertRaises(ValueError):e.close('id')
                close.assert_not_called()
if __name__=='__main__':unittest.main()
