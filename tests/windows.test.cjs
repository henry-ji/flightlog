const {test} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const root = path.join(__dirname,"..");
require("../windows/stage.cjs");
const dir = path.join(root,"dist/windows-web");
const page = fs.readFileSync(path.join(dir,"index.html"),"utf8");

test("Windows assets are self-contained and exclude local data", () => {
  assert.deepEqual(fs.readdirSync(dir).sort(),["bridge.js","index.html","ios","js","panel.css","panel.js","styles.css","vendor"]);
  assert.ok(page.indexOf("bridge.js") < page.indexOf("js/data.js"));
  assert.ok(page.indexOf("panel.js") < page.indexOf("js/liquid-glass.js"));
  for (const [,src] of page.matchAll(/<script src="([^"?]+)/g)) {
    new vm.Script(fs.readFileSync(path.join(dir,src),"utf8"),{filename:src});
  }
  assert.ok(fs.statSync(path.join(dir,"ios/FlightLog/LandMask.png")).size > 1000);
});

test("Tauri commands preserve the native storage, error and export contract", async () => {
  const calls = [];
  const window = {__TAURI__:{core:{invoke: async (op,args) => {
    calls.push([op,args]);
    if (args.channel === "bad") throw "invalid";
    if (op === "read") return '{"flights":[]}';
    if (op === "export_file") return false;
  }}}};
  vm.runInNewContext(fs.readFileSync(path.join(dir,"bridge.js"),"utf8"), {window,navigator:{language:"zh-CN"}});
  const api = window.flightlogNative;
  assert.equal(api.systemLanguage,"zh-CN");
  assert.equal((await api.read("data")).text,'{"flights":[]}');
  assert.equal((await api.write("data",'{"flights":[]}')).ok,true);
  assert.equal((await api.write("bad","{}")).error,"invalid");
  assert.equal(await api.exportExcel("log.xlsx","YWJj"),false);
  await api.fetch({method:"GET"});
  assert.deepEqual(calls.map(c=>c[0]),["read","write","write","export_file","request"]);
});

test("Windows filters do not change log filters or the underlying records", () => {
  const source = fs.readFileSync(path.join(dir,"js/app.js"),"utf8");
  const state = {flights:[{id:"1",num:"CA 123",date:"2025-03-01",airline:"CA",dep:"PEK",arr:"SHA"},
    {id:"2",num:"MU123",date:"2026-02-01",airline:"MU",dep:"SHA",arr:"PEK"}]};
  const context = {state,logFilters:{q:"MU",sort:"date-desc"},getAirports:()=>({}),airlineInfo:name=>({name})};
  vm.runInNewContext(source.slice(source.indexOf("function matchesRoute("),source.indexOf("function renderLogToolbarOptions")),context);
  assert.equal(context.filteredFlights({q:"PEK",airline:"CA",year:"2025",sort:"date-desc"})[0].id,"1");
  assert.equal(context.filteredFlights()[0].id,"2");
  assert.equal(state.flights.length,2);
});

test("a slow disk write cannot clear a newer pending change", async () => {
  const code = fs.readFileSync(path.join(dir,"js/data.js"),"utf8");
  const calls = [], pending = [];
  let timer, finish;
  const context = vm.createContext({
    NATIVE:{recoverPendingWrites:true}, STORE_KEY:"data", SETTINGS_KEY:"settings", failedMirrors:new Set(),
    setTimeout: cb=>{timer=cb;},clearTimeout(){},
    setPending:(channel,value)=>pending.push(value),
    updateDiskStatus(){},
    diskPut:async (channel,value)=>{
      calls.push(value);
      if (value===1) await new Promise(resolve=>{finish=resolve;});
      return {ok:true};
    }
  });
  vm.runInContext(code.slice(code.indexOf("let diskReady"),code.indexOf("function pendingFlags"))+
    code.slice(code.indexOf("function queueDiskSave"),code.indexOf("/* 服务恢复")),context);
  context.queueDiskSave("data",()=>1);
  timer();
  await Promise.resolve();
  context.queueDiskSave("data",()=>2);
  finish();
  await vm.runInContext("diskChain",context);
  assert.equal(pending.at(-1),true);
  timer();
  await vm.runInContext("diskChain",context);
  assert.deepEqual(calls,[1,2]);
  assert.equal(pending.at(-1),false);
  context.failedMirrors.add("data");
  context.queueDiskSave("data",()=>3);
  assert.equal(pending.at(-1),false);
});

test("camera conversion preserves centre and local scale across projections", () => {
  const source = fs.readFileSync(path.join(dir,"js/app.js"),"utf8");
  const context = vm.createContext({});
  vm.runInContext(source.slice(source.indexOf("function globeCameraToMap("), source.indexOf("function setBasemap(")),context);
  for (const latitude of [0,31,-48,80]) {
    const target={latitude,longitude:179.5,zoom:12};
    const online=context.globeCameraToMap(target,1240,720);
    const offline=context.mapCameraToGlobe({lat:online.latitude,lng:online.longitude},online.zoom,1240,720);
    assert.ok(Math.abs(offline.zoom-target.zoom)<1e-10);
    assert.equal(offline.latitude,target.latitude);
    assert.equal(offline.longitude,target.longitude);
  }
});
