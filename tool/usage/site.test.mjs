import { readFileSync } from "node:fs";
import { test } from "node:test";
import assert from "node:assert/strict";
import vm from "node:vm";

const read = name => readFileSync(new URL("../../distribution-site/" + name, import.meta.url), "utf8");
const script = read("release.js");
const release = JSON.parse(read("release.json"));
const usageOrigin = "https://studyshift-usage.example.workers.dev";

async function simulate(dataset, navigator = {}) {
  const requests = [];
  const buttons = {};
  for (const key of ["downloadLink", "driveFallback", "usageNotice"]) {
    buttons[key] = {
      addEventListener(_, listener) { this.click = listener; },
      setAttribute() {},
      removeAttribute(name) { delete this[name]; },
      hasAttribute(name) { return !!this[name]; }
    };
  }
  vm.runInNewContext(script, {
    URL,
    window: { navigator, location: new URL("https://kurojay246.github.io/StudyShift/") },
    document: {
      documentElement: {dataset, style: {}},
      getElementById: id => buttons[id],
      querySelector: () => null
    },
    fetch: async (url, opts) => {
      if (url === "release.json") return {ok:true, json:async()=>release};
      requests.push([url,opts]);
      throw Error("offline");
    }
  });
  await new Promise(resolve => setImmediate(resolve));
  for (const key of ["downloadLink","driveFallback"]) {
    const button = buttons[key];
    assert.match(button.href, /^https:\/\/drive\./);
    button.click?.();
  }
  return requests;
}

test("no click reporting by default or when privacy signals are set", async()=>{
  assert.deepEqual(await simulate({}),[]);
  assert.deepEqual(await simulate({usageOrigin},{globalPrivacyControl:true}),[]);
  assert.deepEqual(await simulate({usageOrigin},{doNotTrack:"1"}),[]);
});

test("only a configured click sends an empty request, without blocking navigation",async()=>{
  const requests = await simulate({usageOrigin});
  assert.equal(requests.length,2);
  for (const [url, opts] of requests) {
    assert.equal(url, usageOrigin+"/download");
    assert.equal(opts.credentials,"omit");
    assert.equal(opts.referrerPolicy,"no-referrer");
    assert.equal(opts.body,undefined);
  }
});
