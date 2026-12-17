const fs=require('node:fs'), path=require('node:path'), assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..');
const read=n=>fs.readFileSync(path.join(root,n),'utf8');
const check=n=>assert(fs.existsSync(path.join(root,n.split('?')[0])),`Missing dependency: ${n}`);
for(const m of read('index.html').matchAll(/(?:src|href)="([^"]+)"/g)) if(!/^(https?:|#)/.test(m[1])) check(m[1]);
for(const icon of JSON.parse(read('manifest.webmanifest')).icons) check(icon.src);
for(const m of read('app.js').matchAll(/logo(?:-white)?\.svg/g)) check(m[0]);
for(const n of ['README.md','CHANGELOG.md','ROADMAP.md','docs/USER-GUIDE.md','docs/INSTALL.md','migrations/README.md','tests/README.md','THIRD-PARTY-NOTICES.txt']) check(n);
console.log('PASS: runtime dependencies, manifest icons, documentation');
