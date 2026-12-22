// Turns scenes from export.luau into pictures.
//
//   node tools/preview/render.js <scene.json> <shots.json> <out dir> [three build dir]
//
// shots.json: { options: {...}, shots: [{ name, from: [x,y,z], at: [x,y,z], fov, span, width, height }] }
// Needs playwright (with a Chromium) and three (npm install three).
const fs = require('fs'), http = require('http'), path = require('path');
const { chromium } = require('playwright');

const [scene, shotsFile, out, threeDir] = process.argv.slice(2);
if (!scene || !shotsFile || !out) { console.error('usage: node render.js <scene.json> <shots.json> <out dir> [three build dir]'); process.exit(2); }
const three = threeDir || path.join(path.dirname(require.resolve('three')), '.');
const files = {
  '/': [path.join(__dirname, 'page.html'), 'text/html'],
  '/scene.js': [path.join(__dirname, 'scene.js'), 'text/javascript'],
  '/three.module.js': [path.join(three, 'three.module.js'), 'text/javascript'],
  '/scene.json': [scene, 'application/json'],
};
const server = http.createServer((req, res) => {
  const hit = files[req.url];
  if (!hit) { res.writeHead(404); res.end(); return; }
  res.writeHead(200, { 'content-type': hit[1] });
  fs.createReadStream(hit[0]).pipe(res);
});

(async () => {
  const { options = {}, shots } = JSON.parse(fs.readFileSync(shotsFile, 'utf8'));
  fs.mkdirSync(out, { recursive: true });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const started = Date.now(), took = () => ((Date.now() - started) / 1000).toFixed(1) + 's';
  const browser = await chromium.launch({ args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'] });
  const page = await browser.newPage({ viewport: { width: 1280, height: 720 } });
  page.on('pageerror', (e) => { console.error('page error:', e.message); process.exitCode = 1; });
  page.on('console', (m) => { if (m.type() === 'error' || m.type() === 'warning') console.error(m.type() + ':', m.text().slice(0, 1500)); });
  page.setDefaultTimeout(240000);
  await page.goto(`http://127.0.0.1:${server.address().port}/`);
  await page.waitForFunction('window.ready');
  console.log('scene', JSON.stringify(await page.evaluate(([o]) => window.setup('/scene.json', o), [options])), took());
  for (const shot of shots) {
    Object.assign(shot, { width: shot.width || 1280, height: shot.height || 720 });
    const png = await page.evaluate((s) => { window.shoot(s); return document.querySelector('canvas').toDataURL('image/jpeg', 0.9); }, shot);
    fs.writeFileSync(path.join(out, shot.name + '.jpg'), Buffer.from(png.split(',')[1], 'base64'));
    console.log(shot.name, took());
  }
  await browser.close();
  server.close();
})();
