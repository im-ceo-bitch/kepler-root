from pathlib import Path
import os,stat,subprocess,sys,tempfile,unittest,zipfile
SCRIPT=Path(__file__).resolve().parents[1]/'unpack.py'
class UnpackTests(unittest.TestCase):
 def run_zip(self,extra=None,wrapper='',existing_link=False):
  temp=tempfile.TemporaryDirectory();self.addCleanup(temp.cleanup);root=Path(temp.name)
  (root/'.github/workflows').mkdir(parents=True);protected=root/'.github/workflows/build.yml';protected.write_text('keep')
  if existing_link:(root/'App').symlink_to(root/'.github',target_is_directory=True)
  with zipfile.ZipFile(root/'root-update.zip','w') as z:
   z.writestr(wrapper+'project.yml','name: SpyderRoot')
   z.writestr(wrapper+'App/SpyderRootApp.swift','import SwiftUI')
   if extra:extra(z)
  result=subprocess.run([sys.executable,str(SCRIPT)],cwd=root,capture_output=True,text=True)
  self.assertEqual(protected.read_text(),'keep')
  return root,result
 def test_root_archive_applied_and_removed(self):
  root,r=self.run_zip();self.assertEqual(r.returncode,0,r.stderr);self.assertTrue((root/'project.yml').exists());self.assertFalse((root/'root-update.zip').exists())
 def test_single_wrapper_supported(self):
  root,r=self.run_zip(wrapper='release/');self.assertEqual(r.returncode,0,r.stderr);self.assertTrue((root/'App/SpyderRootApp.swift').is_file())
 def test_workflows_preserved(self):
  _,r=self.run_zip(lambda z:z.writestr('.github/workflows/build.yml','overwrite'));self.assertEqual(r.returncode,0,r.stderr)
 def test_traversal_rejected(self):
  _,r=self.run_zip(lambda z:z.writestr('../escape','bad'));self.assertNotEqual(r.returncode,0)
 def test_private_key_rejected(self):
  _,r=self.run_zip(lambda z:z.writestr('AuthKey.p8','secret'));self.assertNotEqual(r.returncode,0)
 def test_archive_symlink_rejected(self):
  def symlink(z):
   info=zipfile.ZipInfo('link');info.create_system=3;info.external_attr=(stat.S_IFLNK|0o777)<<16;z.writestr(info,'../escape')
  _,r=self.run_zip(symlink);self.assertNotEqual(r.returncode,0)
 def test_existing_repository_symlink_rejected(self):
  _,r=self.run_zip(existing_link=True);self.assertNotEqual(r.returncode,0)
 def test_patch_package_leaves_current_sources_untouched(self):
  with tempfile.TemporaryDirectory() as temp:
   root=Path(temp); app=root/'App'; app.mkdir(); source=app/'SpyderRootApp.swift'; source.write_text('current')
   archive=root/'root-update-ui-2.0.zip'
   with zipfile.ZipFile(archive,'w') as z:
    z.writestr('README-RU.md','UI patch bundle'); z.writestr('01-root-interface.patch','patch'); z.writestr('reference/App/SpyderRootApp.swift','old')
   r=subprocess.run([sys.executable,str(SCRIPT)],cwd=root,capture_output=True,text=True)
   self.assertNotEqual(r.returncode,0); self.assertIn('contains source patches',r.stderr)
   self.assertEqual(source.read_text(),'current'); self.assertTrue(archive.is_file()); self.assertFalse((root/'reference').exists())
 def test_multiple_archives_rejected(self):
  temp=tempfile.TemporaryDirectory();self.addCleanup(temp.cleanup);root=Path(temp.name)
  for name in ['root-update.zip','root-update-old.zip']:(root/name).write_bytes(b'')
  r=subprocess.run([sys.executable,str(SCRIPT)],cwd=root,capture_output=True)
  self.assertNotEqual(r.returncode,0)
