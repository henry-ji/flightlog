// Only ship the public frontend. Never point frontendDist at the repository.
const fs = require("node:fs");
const path = require("node:path");
const root = path.resolve(__dirname, "..");
const out = path.join(root, "dist/windows-web");
fs.rmSync(out, {recursive:true, force:true});
for (const name of ["styles.css", "js", "vendor", "ios/FlightLog/LandMask.png"]) {
  fs.cpSync(path.join(root,name), path.join(out,name), {recursive:true});
}
for (const name of ["bridge.js", "panel.js", "panel.css"]) {
  fs.copyFileSync(path.join(__dirname,name), path.join(out,name));
}
const page = fs.readFileSync(path.join(root,"index.html"),"utf8")
  .replace("</head>", '<link rel="stylesheet" href="panel.css">\n<script src="bridge.js"></script>\n</head>')
  .replace('<script src="js/liquid-glass.js', '<script src="panel.js"></script>\n<script src="js/liquid-glass.js');
fs.writeFileSync(path.join(out,"index.html"),page);
