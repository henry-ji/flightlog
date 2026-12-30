// Isolated UI smoke test for Windows machines without a Rust toolchain.
const fs = require("node:fs"), path = require("node:path");
require("./stage.cjs");
const dir = path.resolve(__dirname,"../dist/windows-web");
const html = fs.readFileSync(path.join(dir,"index.html"),"utf8");
const sample = [
  {id:"1",num:"CA1501",airline:"CA",dep:"PEK",arr:"SHA",date:"2025-03-01"},
  {id:"2",num:"MU5110",airline:"MU",dep:"SHA",arr:"PEK",date:"2026-06-02"},
  {id:"3",num:"CA1315",airline:"CA",dep:"PEK",arr:"CAN",date:"2026-09-01"}
];
async function verify() {
  const check = (test,label) => {if(!test) throw Error(label);};
  const count = () => document.querySelectorAll("#win-tickets .route-ticket").length;
  for(let n=0;n<100 && count()!==3;n++) await new Promise(r=>setTimeout(r,50));
  check(count()===3,"tickets");
  $("win-year").value="2026";
  $("win-year").dispatchEvent(new Event("change"));
  check(count()===2 && offlineGlobe.routes.length===2,"year");
  $("win-search").value="MU";
  $("win-search").dispatchEvent(new Event("input"));
  check(count()===1 && mapFlights()[0].id==="2","search");
  $("win-grip").click();
  check($("win-body").inert,"collapse");
  $("win-search").click();
  check(!$("win-body").inert,"expand");
  $("win-search").value=$("win-year").value="";
  $("win-search").dispatchEvent(new Event("input"));
  $("win-search").blur();
  openMapDrawer("PEK","SHA");
  check(count()===2,"route");
  $("win-clear").click();
  openMapDrawer("CAN");
  check(count()===1,"airport");
  $("win-clear").click();
  $("win-sort").value="date-asc";
  $("win-sort").dispatchEvent(new Event("change"));
  check(document.querySelector("#win-tickets .route-ticket").dataset.id==="1","sort");
  $("win-play").click();
  await new Promise(r=>setTimeout(r,350));
  check($("win-play").disabled || !$("win-light").hidden,"replay");
  check(await offlineGlobe.surface.ready !== false,"texture");
  document.title="PASS - FlightLog UI";
}
const mock = `<script>window.__TAURI__={core:{invoke:async(op,{channel})=>op==="read"?JSON.stringify(channel==="data"?{flights:${JSON.stringify(sample)}}:{}):null}};</script>`;
fs.writeFileSync(path.join(dir,"preview.html"),html.replace('<script src="bridge.js">',mock+'<script src="bridge.js">')
  .replace("</body>",`<script>(${verify})().catch(e=>document.title="FAIL "+e.message)</script></body>`));
const server = require("node:http").createServer((req,res)=>{
  const file = path.resolve(dir,"."+new URL(req.url,"http://localhost").pathname);
  if(!file.startsWith(dir+path.sep)||!fs.existsSync(file)||!fs.statSync(file).isFile()) {res.writeHead(404);return res.end();}
  res.setHeader("Content-Type",({".js":"text/javascript",".css":"text/css",".html":"text/html",".png":"image/png"})[path.extname(file)] || "application/octet-stream");
  fs.createReadStream(file).pipe(res);
});
server.listen(0,"127.0.0.1",()=>{
  const url = "http://127.0.0.1:"+server.address().port+"/preview.html";
  console.log(url);
  if (process.platform==="win32") require("node:child_process").spawn("cmd.exe",["/c","start","",url]);
});
