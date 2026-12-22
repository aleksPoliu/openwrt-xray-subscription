// Generate data only. Private signing keys are never read by this script.
import fs from 'node:fs';
import crypto from 'node:crypto';
const [releasePath, podkopPath, output = 'updates/stable.json'] = process.argv.slice(2);
if (!releasePath || !podkopPath) throw Error('Usage: node tools/make-manifest.mjs release.json podkop-release.json [output]');
const release = JSON.parse(fs.readFileSync(releasePath));
const podkop = JSON.parse(fs.readFileSync(podkopPath));
const version = fs.readFileSync('source/payload/software-version.txt', 'utf8').trim();
if (release.tag_name !== 'v' + version) throw Error('Release/source version mismatch');
function asset(metadata, name, local) {
  const a = metadata.assets.find(a => a.name === name);
  if (!a) throw Error('Missing asset: ' + name);
  const sha256 = local ? crypto.createHash('sha256').update(fs.readFileSync(local)).digest('hex') : a.digest?.replace(/^sha256:/, '');
  if (!/^[a-f0-9]{64}$/.test(sha256)) throw Error('Missing authenticated SHA256: ' + name);
  if (local && a.digest && a.digest !== 'sha256:' + sha256) throw Error('Uploaded asset differs: ' + name);
  // Draft releases use a temporary "untagged-..." URL until publication.
  const url = a.browser_download_url.replace(/\/releases\/download\/[^/]+\//,
    '/releases/download/' + encodeURIComponent(metadata.tag_name) + '/');
  return { name, url, api: a.url, sha256, size: a.size };
}
const name = 'xray-podkop-subscription-universal-' + version;
const pv = podkop.tag_name.replace(/^v/, '');
const manifest = {
  schema: 1,
  revision: Number(fs.readFileSync('source/payload/software-revision.txt', 'utf8').trim()),
  channel: 'stable',
  branches: ['24.10', '25.12'],
  app: { version, opkg: asset(release, name + '.ipk', name + '.ipk'), apk: asset(release, name + '.apk', name + '.apk') },
  bootstrap: asset(release, 'xray-software-update.sh', 'source/payload/xray-software-update'),
  podkop: { version: pv,
    opkg: { core: asset(podkop, `podkop-v${pv}-r1-all.ipk`), luci: asset(podkop, `luci-app-podkop-v${pv}-r1-all.ipk`), ru: asset(podkop, `luci-i18n-podkop-ru-${pv}.ipk`) },
    apk: { core: asset(podkop, `podkop-${pv}-r1.apk`), luci: asset(podkop, `luci-app-podkop-${pv}-r1.apk`), ru: asset(podkop, `luci-i18n-podkop-ru-${pv}.apk`) }
  }
};
fs.mkdirSync('updates', { recursive: true });
fs.writeFileSync(output, JSON.stringify(manifest, null, 2) + '\n');
console.log('Manifest generated for', version, '/ Podkop', pv);
