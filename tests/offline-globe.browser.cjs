const { chromium } = require("playwright-core");
const { pathToFileURL } = require("node:url");
const { readFileSync } = require("node:fs");
const path = require("node:path");
const root = path.resolve(__dirname, "..");

async function checkCoasts(androidSource) {
  for (const forceSoftware of [false, true]) {
    const globe = new OfflineGlobeSurface(document.createElement("div"), { forceSoftware });
    if (!await globe.ready) throw Error("Missing land mask");
    if (!forceSoftware) {
      if (globe.mode !== "webgl2") throw Error("WebGL2 surface unavailable");
      const gl = globe.gl;
      const shader = gl.createShader(gl.FRAGMENT_SHADER);
      gl.shaderSource(shader, androidSource);
      gl.compileShader(shader);
      if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(shader));
      gl.deleteShader(shader);
    }
    globe.resize(400, 300, 2);
    const canvas = forceSoftware ? globe.softwareCanvas : globe.canvas;
    const capture = () => {
      const copy = document.createElement("canvas");
      copy.width = canvas.width;
      copy.height = canvas.height;
      const ctx = copy.getContext("2d");
      ctx.drawImage(canvas, 0, 0);
      return ctx.getImageData(0, 0, copy.width, copy.height).data;
    };
    for (const zoom of [1, 5]) {
      const camera = { latitude: 31, longitude: 121, zoom };
      globe.render(camera);
      const still = capture();
      globe.render(camera, { interactive: true });
      const drag = capture();
      if (still.length !== drag.length || still.some((v, i) => v !== drag[i])) {
        throw Error(globe.mode + " changed terrain on drag at zoom " + zoom);
      }
      // A short pan across the date line should be as smooth as adjacent steps.
      const pan = longitude => {
        globe.render({ latitude: 65, longitude, zoom }, { interactive: true });
        return capture();
      };
      let prev = pan(179.97);
      const changes = [179.99, -179.99, -179.97].map(lon => {
        const next = pan(lon);
        let delta = 0;
        for (let i = 0; i < next.length; i++) delta += Math.abs(next[i] - prev[i]);
        prev = next;
        return delta;
      });
      if (!changes[1] || changes[1] > 2 * Math.max(changes[0], changes[2])) {
        throw Error(globe.mode + " discontinuous pan " + changes);
      }
    }
    globe.destroy();
  }
}

(async () => {
  const channel = process.env.FLIGHTLOG_BROWSER || "msedge";
  const browser = await chromium.launch({
    channel: channel === "chromium" ? undefined : channel,
    args: ["--enable-unsafe-swiftshader", "--allow-file-access-from-files"]
  });
  try {
    const page = await browser.newPage();
    await page.goto(pathToFileURL(path.join(root, "index.html")).href);
    await page.evaluate(checkCoasts, readFileSync(path.join(root, "android/app/src/main/assets/globe.frag"), "utf8"));
    console.log("Offline globe drag and date line checks passed");
  } finally {
    await browser.close();
  }
})();
