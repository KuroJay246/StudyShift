// Private snapshot. Only approved aggregate fields are read from StudyShift D1.
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { writeFile, rename, mkdir } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const output = join(root, 'output');
const site = 'https://kurojay246.github.io/StudyShift/';
const now = new Date();
const month = now.toISOString().slice(0,7);
const sql = 'SELECT month, active_installations, download_clicks FROM monthly_usage ORDER BY month DESC LIMIT 12';

const buildSql = `SELECT month, build, installs, updates FROM build_usage
  WHERE month IN (SELECT DISTINCT month FROM build_usage ORDER BY month DESC LIMIT 12)
  ORDER BY month DESC, build DESC`;

async function counts(sql, fields) {
  const local = process.env.LOCALAPPDATA;
  const env = { ...process.env, XDG_CONFIG_HOME: join(local,'StudyShift','Cloudflare'), WRANGLER_SEND_METRICS: 'false' };
  const cli = process.env.STUDYSHIFT_WRANGLER_JS ||
    join(process.env.APPDATA,'npm','node_modules','wrangler','bin','wrangler.js');
  const {stdout} = await promisify(execFile)(process.execPath,[cli,'d1','execute','studyshift-usage','--remote','--json','--command',sql],
      {cwd:output, env, timeout:35000, windowsHide:true});
  const rows = JSON.parse(stdout)[0].results;
  if (!Array.isArray(rows) || !rows.every(r=>typeof r.month==='string' &&
        /^\d{4}-(0[1-9]|1[012])$/.test(r.month) &&
        fields.every(key=>Number.isSafeInteger(r[key]) && r[key]>=(key==='build'?1:0)))) throw Error('Invalid aggregate report');
  return rows;
}

async function check(path, parse) {
  const res = await fetch(site+path,{signal:AbortSignal.timeout(12000), redirect:'error', cache:'no-store'});
  if (!res.ok) throw Error('Site unavailable');
  return parse(await res.text());
}
await mkdir(output,{recursive:true});
const [rows, builds, home, feed] = await Promise.all([
  counts(sql, ['active_installations','download_clicks']).catch(()=>null),
  counts(buildSql, ['build','installs','updates']).catch(()=>null),
  check('',text=>text.includes('StudyShift') && /<title>StudyShift/.test(text)).catch(()=>false),
  check('release.json',text=>{
    const v=JSON.parse(text);
    if (v.schemaVersion!==2 || v.applicationId!=='app.shiftstudy.mobile' || !v.available ||
        !/^\d+\.\d+\.\d+$/.test(v.version) || !Number.isSafeInteger(v.versionCode) ||
        !/^https:\/\//.test(v.apkUrl)) throw Error('Unexpected release');
    return v;
  }).catch(()=>null)
]);
const current = rows?.find(r=>r.month===month);
const dateLabel = m => new Date(m+'-01T00:00:00Z').toLocaleString('en-GB',{month:'long',year:'numeric',timeZone:'UTC'});
const metric = n => n===undefined?'—':n.toLocaleString('en-GB');
const status = ok => ok ? '<strong>● Online</strong>' : '<strong class="warning">Check failed</strong>';
const html = `<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src 'self' file:">
<title>StudyShift · Owner report</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#0c1119;color:#eef5ff;font:16px/1.5 'Segoe UI',sans-serif;font-variant-numeric:tabular-nums}
main{max-width:960px;padding:32px 22px;margin:auto}header,.line{display:flex;align-items:center;gap:12px;flex-wrap:wrap}header{padding-bottom:22px;border-bottom:1px solid #283445}
b{font-size:22px}span,strong{color:#72e1ca}header small{margin-left:auto}small,p{color:#b5c2d6;font-size:14px}h1{font-size:clamp(27px,5vw,38px);margin:28px 0 14px;letter-spacing:-.03em}h2{font-size:20px;margin:26px 0 10px}section{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(295px,100%),1fr));gap:14px}
article{border-radius:17px;background:#172230;padding:20px}article p{margin:5px 0 0}em{display:block;font-size:42px;line-height:1.3;font-weight:600;font-style:normal;color:#9acaFF}strong{margin-left:auto}.warning{color:#ffca83}
table{width:100%;border-collapse:collapse}td,th{padding:13px 4px;text-align:right;border-bottom:1px solid #2b394b}th{font-size:14px;color:#c7d1df}td:first-child,th:first-child{text-align:left}a{color:#98cdff}footer{margin-top:28px}
</style><main><header><img src="../distribution-site/assets/studyshift-approved-favicon-48.png" width="38" height="38" alt=""><b>Study<span>Shift</span></b> Owner report <small>Checked ${now.toISOString().slice(0,16).replace('T',' ')} UTC</small></header>
<h1>${dateLabel(month)} activity</h1>
${current?'':'<p class="warning">'+(rows?'No monthly report received yet.':'Usage unavailable. Check the private Cloudflare login and connection.')+'</p>'}
<section><article>Participating installations<em>${metric(current?.active_installations)}</em><p>Only installations that opt in and report this month. One person may use several devices.</p></article>
<article>Download clicks<em>${metric(current?.download_clicks)}</em><p>Includes repeat clicks and fallback links. A click does not confirm a completed download or install.</p></article></section>
<h2>Android first opens by build</h2>
<p>Opt-in reports confirm the app opened after a fresh install or update. One installation can report several builds. These counts cannot establish how many people currently use the app.</p>
${builds===null?'<p class="warning">Build reporting unavailable. Check the database schema and connection.</p>':
  !builds.length?'<p>No first opens reported yet.</p>':
  '<div style="overflow-x:auto"><table aria-label="Android first opens"><thead><tr><th>Month (UTC)</th><th>Build</th><th>Fresh installs</th><th>Updates</th></tr></thead><tbody>'+
  builds.map(r=>'<tr><td>'+dateLabel(r.month)+'</td><td>'+r.build+'</td><td>'+metric(r.installs)+'</td><td>'+metric(r.updates)+'</td></tr>').join('')+'</tbody></table></div>'}
<h2>Service checks</h2><section>
<article><div class="line"><a href="${site}">Download website</a>${status(home)}</div><p>Checked the public StudyShift page.</p></article>
<article><div class="line"><a href="${site}release.json">Update manifest</a>${status(feed)}</div><p>${feed?'Stable '+feed.version+' · Build '+feed.versionCode:'Release details unavailable'}</p></article></section>
<p>Point-in-time checks only. APK delivery and installation are not tested here.</p>
<h2>Monthly history</h2>
${rows?.length?'<table><thead><tr><th>Month (UTC)</th><th>Participating installs</th><th>Download clicks</th></tr></thead><tbody>'+rows.map(r=>'<tr><td>'+dateLabel(r.month)+'</td><td>'+metric(r.active_installations)+'</td><td>'+metric(r.download_clicks)+'</td></tr>').join('')+'</tbody></table>':'<p>No history available.</p>'}
<footer><p>Private snapshot · Open <b style="font-size:inherit">StudyShift-dashboard.cmd</b> again to refresh. Up to 12 reported months are shown.</p></footer></main></html>`;
const file = join(output,'StudyShift-dashboard.html');
await writeFile(file+'.tmp',html);
await rename(file+'.tmp',file);
console.log('Dashboard refreshed. Website:',home,'Update feed:',feed?.version ?? 'unavailable','Usage:',rows ? 'loaded' : 'unavailable','First opens:',builds ? 'loaded' : 'unavailable');
