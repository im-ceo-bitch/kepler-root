// Determine the next unique CFBundleVersion from App Store Connect.
// Node.js 18+ built-ins only; no P12 or provisioning profile needed.
import { createPrivateKey, sign } from 'node:crypto';
import { readFileSync, appendFileSync } from 'node:fs';

const API = 'https://api.appstoreconnect.apple.com';
const { APP_STORE_CONNECT_KEY_ID: kid, APP_STORE_CONNECT_ISSUER_ID: iss,
        ASC_KEY_PATH: keyPath, BUNDLE_ID: bundleID,
        GITHUB_ENV: envFile, GITHUB_RUN_NUMBER: runNum } = process.env;
for (const [name, value] of Object.entries({ kid, iss, keyPath, bundleID, envFile, runNum })) {
  if (!value) throw new Error(`Required build-number parameter is missing: ${name}`);
}
const json64 = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const now = Math.floor(Date.now() / 1000);
const payload = { iss, iat: now - 30, exp: now + 600, aud: 'appstoreconnect-v1' };
const unsigned = `${json64({ alg: 'ES256', kid, typ: 'JWT' })}.${json64(payload)}`;
const key = createPrivateKey(readFileSync(keyPath));
const jwt = `${unsigned}.${sign('sha256', Buffer.from(unsigned),
  { key, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;

async function getPage(url) {
  const target = new URL(url, API);
  if (target.protocol !== 'https:' || target.hostname !== 'api.appstoreconnect.apple.com') {
    throw new Error('Refusing a non-Apple API pagination URL');
  }
  for (let retry = 0; retry < 4; retry++) {
    const resp = await fetch(target, {
      headers: { Authorization: `Bearer ${jwt}`, Accept: 'application/json' },
      signal: AbortSignal.timeout(20000),
    });
    if (resp.ok) return await resp.json();
    if ((resp.status === 429 || resp.status >= 500) && retry < 3) {
      await new Promise(resolve => setTimeout(resolve, 1500 * (retry + 1)));
      continue;
    }
    throw new Error(`App Store Connect API returned HTTP ${resp.status}. Verify that the API key can read Apps and Builds.`);
  }
  throw new Error('Cannot retrieve App Store Connect builds');
}

const appsURL = new URL('/v1/apps', API);
appsURL.searchParams.set('filter[bundleId]', bundleID);
appsURL.searchParams.set('fields[apps]', 'bundleId');
appsURL.searchParams.set('limit', '2');
const apps = (await getPage(appsURL)).data || [];
const matches = apps.filter(a => a.attributes?.bundleId === bundleID);
if (matches.length !== 1) throw new Error(`Expected exactly one App Store Connect app for ${bundleID}; got ${matches.length}`);
const appID = matches[0].id;

const buildsURL = new URL(`/v1/apps/${encodeURIComponent(appID)}/builds`, API);
buildsURL.searchParams.set('fields[builds]', 'version');
buildsURL.searchParams.set('limit', '200');
let nextURL = buildsURL.href;
let maxExisting = 0;
let pageCount = 0;
while (nextURL) {
  if (++pageCount > 250) throw new Error('Too many App Store Connect build pages; refusing to guess a build number');
  const page = await getPage(nextURL);
  for (const build of (page.data || [])) {
    const version = build.attributes?.version;
    if (typeof version === 'string' && /^\d+$/.test(version)) {
      const number = Number(version);
      if (Number.isSafeInteger(number)) maxExisting = Math.max(maxExisting, number);
    }
  }
  nextURL = page.links?.next || null;
}
const workflowRunNumber = Number(runNum);
if (!Number.isSafeInteger(workflowRunNumber) || workflowRunNumber < 1) throw new Error('Invalid GITHUB_RUN_NUMBER');
const nextBuild = Math.max(maxExisting + 1, workflowRunNumber * 10 + Number(process.env.GITHUB_RUN_ATTEMPT || 1) * 2);
if (!Number.isSafeInteger(nextBuild)) throw new Error('Build number exceeds safe integer range');
appendFileSync(envFile, `BUILD_NUMBER=${nextBuild}\n`);
console.log(`App Store Connect highest build: ${maxExisting}; next build: ${nextBuild}`);
