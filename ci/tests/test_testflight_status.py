"""Exercise the real ASC status script with a local mock fetch and throwaway key."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = r'''
import {generateKeyPairSync} from 'node:crypto';
import {writeFileSync} from 'node:fs';
const key = generateKeyPairSync('ec', {namedCurve:'prime256v1'}).privateKey;
writeFileSync(process.env.ASC_KEY_PATH, key.export({type:'pkcs8',format:'pem'}));
const mode = process.env.MOCK_STATUS;
let time = 1800000000000;
Date.now = () => (time += 20 * 60 * 1000);
const originalTimeout = globalThis.setTimeout;
globalThis.setTimeout = (fn, delay, ...args) => originalTimeout(fn, Math.min(delay, 1), ...args);
let first = true;
globalThis.fetch = async (url) => {
  if (mode === 'retry' && first) {first = false; throw new Error('temporary disconnect');}
  const u = new URL(url);
  let body;
  if (u.pathname === '/v1/apps') body = {data:[{id:'fake-app',attributes:{bundleId:'com.spyder.root'}}]};
  else if (u.pathname === '/v1/apps/fake-app/builds') body = {data:[{attributes:{version:'223'}}]};
  else if (u.pathname === '/v1/builds') {
    const number = u.searchParams.get('filter[version]');
    if (mode === 'pending') body = {data:[]};
    else body = {data:[{attributes:{version:number,processingState:mode==='failed'?'FAILED':'VALID',expired:false},relationships:{preReleaseVersion:{data:{id:'pre'}},buildBetaDetail:{data:{id:'beta'}}}}],included:[{type:'preReleaseVersions',id:'pre',attributes:{version:'2.0',platform:number==='224'?'IOS':'MAC_OS'}},{type:'buildBetaDetails',id:'beta',attributes:{internalBuildState:'IN_BETA_TESTING'}}]};
  } else throw new Error('unexpected API route '+u.pathname);
  return {ok:true,json:async()=>body};
};
if (mode !== 'retry') process.argv.push('--confirm-testflight');
await import('./ci/reserve_build.mjs');
'''

@unittest.skipUnless(shutil.which('node'), 'Node unavailable')
class TestFlightStatusTests(unittest.TestCase):
    def execute(self, status):
        with tempfile.TemporaryDirectory() as directory:
            env = dict(os.environ, MOCK_STATUS=status, APP_STORE_CONNECT_KEY_ID='MOCK', APP_STORE_CONNECT_ISSUER_ID='MOCK', ASC_KEY_PATH=directory+'/key.p8', BUNDLE_ID='com.spyder.root', GITHUB_ENV=directory+'/env', GITHUB_STEP_SUMMARY=directory+'/summary', GITHUB_RUN_NUMBER='1', BUILD_NUMBER='224')
            result = subprocess.run(['node','--input-type=module','-e',SCRIPT],cwd=ROOT,env=env,capture_output=True,text=True,timeout=10)
            summary = Path(env['GITHUB_STEP_SUMMARY'])
            envfile = Path(env['GITHUB_ENV'])
            return result, summary.read_text() if summary.exists() else '', envfile.read_text() if envfile.exists() else ''

    def test_pending_is_not_a_build_failure(self):
        result, summary, _ = self.execute('pending')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('::warning::', result.stderr)
        self.assertIn('availability not confirmed', summary)

    def test_invalid_apple_build_is_still_failure(self):
        result, _, _ = self.execute('failed')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('invalid or blocked TestFlight build', result.stderr)

    def test_confirmed_availability(self):
        result, _, _ = self.execute('ready')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('TESTFLIGHT AVAILABLE FOR BOTH PLATFORMS', result.stdout)

    def test_reservation_retries_temporary_network_failure(self):
        result, _, envfile = self.execute('retry')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('retry 1/3', result.stderr)
        self.assertIn('BUILD_NUMBER=224', envfile)
