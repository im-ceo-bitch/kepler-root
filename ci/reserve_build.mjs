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
const key = createPrivateKey(readFileSync(keyPath));
function token() {
  const now = Math.floor(Date.now() / 1000);
  const payload = { iss, iat: now - 30, exp: now + 600, aud: 'appstoreconnect-v1' };
  const unsigned = json64({ alg: 'ES256', kid, typ: 'JWT' }) + '.' + json64(payload);
  return unsigned + '.' + sign('sha256', Buffer.from(unsigned), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url');
}

async function getPage(url) {
  const target = new URL(url, API);
  if (target.protocol !== 'https:' || target.hostname !== 'api.appstoreconnect.apple.com') {
    throw new Error('Refusing a non-Apple API pagination URL');
  }
  for (let retry = 0; retry < 4; retry++) {
    let resp;
    try {
      resp = await fetch(target, {
        headers: { Authorization: `Bearer ${token()}`, Accept: 'application/json' },
        signal: AbortSignal.timeout(20000),
      });
    } catch (error) {
      if (retry === 3) throw new Error('App Store Connect network request failed after four attempts', { cause: error });
      console.warn(`App Store Connect network request failed; retry ${retry + 1}/3`);
      await new Promise(resolve => setTimeout(resolve, 1500 * (retry + 1)));
      continue;
    }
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

if (process.argv.includes('--confirm-testflight')) {
  const first = Number(process.env.BUILD_NUMBER);
  if (!Number.isSafeInteger(first) || first < 1) throw new Error('Missing validated first build number');
  const expected = [['iOS/iPadOS', first, 'IOS'], ['macOS', first + 1, 'MAC_OS']];
  const summary = process.env.GITHUB_STEP_SUMMARY;
  let lines = [];
  const deadline = Date.now() + 18 * 60_000;
  for (;;) {
    lines = await Promise.all(expected.map(async ([label, number, platform]) => {
      const lookup = new URL('/v1/builds', API);
      lookup.searchParams.set('filter[app]', appID);
      lookup.searchParams.set('filter[version]', String(number));
      lookup.searchParams.set('include', 'buildBetaDetail,preReleaseVersion');
      const found = await getPage(lookup);
      const records = (found.data || []).filter(b => b.attributes?.version === String(number));
      if (records.length === 0) return { label, number, status: 'Not indexed yet' };
      if (records.length !== 1) throw new Error('App Store Connect returned an ambiguous build number');
      const build = records[0];
      const prerelease = found.included?.find(x => x.type === 'preReleaseVersions' && x.id === build.relationships?.preReleaseVersion?.data?.id);
      const detail = found.included?.find(x => x.type === 'buildBetaDetails' && x.id === build.relationships?.buildBetaDetail?.data?.id);
      const processing = build.attributes?.processingState;
      const beta = detail?.attributes?.internalBuildState;
      if (prerelease && (prerelease.attributes?.platform !== platform || prerelease.attributes?.version !== '2.0')) {
        throw new Error('App Store Connect reports the wrong release platform or version');
      }
      return { label, number, status: [processing, beta].filter(Boolean).join(' / ') || 'Pending',
        ready: !!prerelease && processing === 'VALID' && beta === 'IN_BETA_TESTING' && build.attributes?.expired === false,
        blocked: ['FAILED', 'INVALID'].includes(processing) || ['MISSING_EXPORT_COMPLIANCE', 'EXPIRED', 'PROCESSING_EXCEPTION'].includes(beta) };
    }));
    const report = lines.map(x => x.label + ' 2.0 (' + x.number + '): ' + x.status);
    console.log(report.join(' | '));
    if (lines.every(x => x.ready) || lines.some(x => x.blocked) || Date.now() >= deadline) {
      if (summary) appendFileSync(summary, '\n### App Store Connect internal TestFlight status\n' + report.map(x => '- ' + x).join('\n') + '\n');
      if (lines.some(x => x.blocked)) throw new Error('Apple reported an invalid or blocked TestFlight build. Inspect App Store Connect before retrying.');
      if (!lines.every(x => x.ready)) {
        const message = 'Both uploads succeeded, but Apple processing or internal beta assignment is still pending. Check App Store Connect; do not re-upload blindly.';
        console.warn(`::warning::${message}`);
        if (summary) appendFileSync(summary, `\n**Upload accepted; TestFlight availability not confirmed.** ${message}\n`);
        process.exit(0);
      }
      console.log('TESTFLIGHT AVAILABLE FOR BOTH PLATFORMS');
      process.exit(0);
    }
    await new Promise(resolve => setTimeout(resolve, 60_000));
  }
}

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
