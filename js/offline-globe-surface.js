/* FlightLog offline globe: native iOS orthographic projection, local terrain only.
 * The surface owns the background canvas; the caller owns route ink and gestures.
 */
(function (global) {
  "use strict";

  const RAD = Math.PI / 180;
  const DEFAULT_CAMERA = Object.freeze({ longitude: 108, latitude: 31, zoom: 1 });
  const DEFAULT_TEXTURE = "./ios/FlightLog/LandMask.png";
  const clamp = (v, min, max) => Math.min(max, Math.max(min, v));
  const finite = (v, fallback) => typeof v === "number" && Number.isFinite(v) ? v : fallback;
  const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  const mix = (a, b, t) => a + (b - a) * t;
  const fract = (v) => v - Math.floor(v);
  const smooth = (lo, hi, x) => {
    const t = clamp((x - lo) / (hi - lo), 0, 1);
    return t * t * (3 - 2 * t);
  };

  const VERTEX = '#version 300 es\n' + [
    "void main() {",
    "  vec2 triangle[3] = vec2[3](vec2(-1.,-1.), vec2(3.,-1.), vec2(-1.,3.));",
    "  gl_Position = vec4(triangle[gl_VertexID], 0., 1.);",
    "}"
  ].join("\n");

  // FlightLog iOS Globe.metal.txt, translated to WebGL 2 (top-first texture rows).
  const FRAGMENT = '#version 300 es\n' + [
    "precision highp float;",
    "uniform vec4 viewport;",
    "uniform vec3 right, up, front;",
    "uniform bool daylight;",
    "uniform highp sampler2D land;",
    "out vec4 result;",
    "const float PI = 3.141592653589793;",
    "float hashStar(vec2 p) {",
    "  vec3 p3 = fract(p.xyx * 0.1031);",
    "  p3 += dot(p3, p3.yzx + 33.33);",
    "  return fract((p3.x + p3.y) * p3.z);",
    "}",
    "void main() {",
    "  vec2 px = vec2(gl_FragCoord.x, viewport.y - gl_FragCoord.y);",
    "  vec2 p = (px - viewport.xy * .5) / viewport.z;",
    "  p.y = -p.y;",
    "  float radius = length(p);",
    "  vec3 atmosphere = vec3(.14,.68,.98);",
    "  vec3 sun = normalize(vec3(-.55,.72,.33));",
    "  float light = clamp(dot(vec3(p,0.), sun), 0., 1.);",
    "  if (radius > 1.) {",
    "    vec2 cell = px / (viewport.w * 14.);",
    "    vec2 id = floor(cell);",
    "    vec2 origin = vec2(hashStar(id + 5.), hashStar(id + 13.));",
    "    float stars = smoothstep(.925,1.,hashStar(id)) *",
    "                  (1. - smoothstep(0.,.058,length(fract(cell)-origin)));",
    "    float altitude = radius - 1.;",
    "    float glow = exp(-altitude*7.)*.2 + exp(-altitude*53.)*.48;",
    "    if (daylight) {",
    "      result = vec4(vec3(.92,.96,1.) - vec3(.32,.16,.04)*glow,1.);",
    "      return;",
    "    }",
    "    vec3 space = mix(vec3(.015,.033,.076), vec3(.027,.089,.165),",
    "                     clamp(1. - length(p-vec2(-.7,.45))*.4,0.,1.));",
    "    result = vec4(space + atmosphere*(.42+light*.85)*glow + stars*.6,1.);",
    "    return;",
    "  }",
    "  vec3 n = vec3(p, sqrt(max(0., 1. - dot(p,p))));",
    "  vec3 world = n.x * right + n.y * up + n.z * front;",
    "  vec2 uv = vec2(.5 + atan(world.y,world.x) / (2.*PI),",
    "                 .5 - asin(clamp(world.z,-1.,1.)) / PI);",
    "  // Project the local east/north tangents to measure one pixel in UV.",
    "  // This stays continuous across the date line and accounts for foreshortening.",
    "  float cosLat = max(length(world.xy), 0.0001);",
    "  vec3 east = vec3(-world.y, world.x, 0.) / cosLat;",
    "  vec3 north = cross(world, east);",
    "  vec2 slope = vec2(dot(east, front), dot(north, front)) / max(n.z, inversesqrt(viewport.z));",
    "  vec2 footprint = sqrt(1. + slope * slope) / (PI * viewport.z * vec2(2. * cosLat, 1.));",
    "  vec2 texels = footprint * vec2(textureSize(land, 0));",
    "  float lod = max(0., log2(max(texels.x, texels.y)));",
    "  vec2 steps = clamp(footprint, vec2(0.00012, 0.00024), vec2(0.01, 0.02));",
    "  float terrain = textureLod(land, uv, lod).r;",
    "  vec2 x = vec2(steps.x, 0.), y = vec2(0., steps.y);",
    "  float coast = abs(textureLod(land, uv+x, lod).r - textureLod(land, uv-x, lod).r)",
    "              + abs(textureLod(land, uv+y, lod).r - textureLod(land, uv-y, lod).r);",
    "  float lighting = clamp(dot(sun,n)*.65+.45,0.,1.);",
    "  vec3 sea = mix(vec3(.018,.048,.116),vec3(.048,.185,.288),lighting);",
    "  vec3 earth = mix(vec3(.05,.16,.23),vec3(.10,.37,.47),lighting);",
    "  vec3 color = mix(sea,earth,terrain);",
    "  vec2 gridScale = vec2(24.,12.);",
    "  vec2 grid = abs(fract(uv*gridScale+.5)-.5) / (gridScale*steps);",
    "  float trace = 1. - smoothstep(0.,.95,min(grid.x,grid.y));",
    "  if (daylight) {",
    "    sea = mix(vec3(.46,.70,.84),vec3(.76,.90,.98),lighting);",
    "    earth = mix(vec3(.32,.59,.57),vec3(.66,.82,.72),lighting);",
    "    color = mix(sea,earth,terrain) - vec3(.08,.12,.12) *",
    "      (trace*.45*smoothstep(.05,.40,n.z) + min(coast,1.));",
    "    result = vec4(mix(color,vec3(.24,.55,.76),pow(1.-n.z,3.8)),1.);",
    "    return;",
    "  }",
    "  color += trace * vec3(.04,.08,.10) * smoothstep(.05,.40,n.z);",
    "  color += min(coast,1.) * atmosphere * (.14 + lighting*.16);",
    "  color += atmosphere * (.21 + .50*lighting) * pow(1. - n.z,3.8);",
    "  color += vec3(.44,.8,1.) * smoothstep(.990,1.,radius) * (.33+lighting*.55);",
    "  result = vec4(color,1.);",
    "}"
  ].join("\n");

  function vector(latitude, longitude) {
    const lat = latitude * RAD, lon = longitude * RAD;
    const q = Math.cos(lat);
    return [q * Math.cos(lon), q * Math.sin(lon), Math.sin(lat)];
  }

  function normalCamera(camera = {}) {
    return {
      longitude: finite(camera.longitude, DEFAULT_CAMERA.longitude),
      latitude: clamp(finite(camera.latitude, DEFAULT_CAMERA.latitude), -90, 90),
      zoom: clamp(finite(camera.zoom, DEFAULT_CAMERA.zoom), 0.72, 110)
    };
  }

  function basis(camera) {
    const c = normalCamera(camera);
    const right = vector(0, c.longitude + 90);
    const front = vector(c.latitude, c.longitude);
    const up = [
      front[1] * right[2] - front[2] * right[1],
      front[2] * right[0] - front[0] * right[2],
      front[0] * right[1] - front[1] * right[0]
    ];
    return { right, up, front };
  }

  function radius(camera, width, height) {
    return Math.min(width, height) * 0.445 * clamp(finite(camera.zoom, 1), 0.72, 110);
  }

  function projectVector(v, camera, width, height, orientation = basis(camera)) {
    const r = radius(camera, width, height);
    return {
      x: width * 0.5 + r * dot(v, orientation.right),
      y: height * 0.5 - r * dot(v, orientation.up),
      visible: dot(v, orientation.front) > 0
    };
  }

  function unproject(x, y, camera, width, height) {
    const r = radius(camera, width, height);
    if (!(r > 0)) return null;
    const u = (x - width * 0.5) / r, v = (height * 0.5 - y) / r;
    const distance = u * u + v * v;
    // Allow floating-point noise on the limb; outside the disk still is not on Earth.
    if (distance > 1 + 1e-12) return null;
    const z = Math.sqrt(Math.max(0, 1 - distance));
    const { right, up, front } = basis(camera);
    const q = right.map((a, i) => a * u + up[i] * v + front[i] * z);
    return { latitude: Math.asin(clamp(q[2], -1, 1)) / RAD, longitude: Math.atan2(q[1], q[0]) / RAD };
  }

  function createCanvas(host) {
    const canvas = host.ownerDocument.createElement("canvas");
    canvas.setAttribute("aria-hidden", "true");
    canvas.style.cssText = "position:absolute;inset:0;width:100%;height:100%;display:block;pointer-events:none;";
    host.appendChild(canvas);
    return canvas;
  }

  function compile(gl, type, source) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) {
      const detail = gl.getShaderInfoLog(shader);
      gl.deleteShader(shader);
      throw new Error(detail || "Offline globe shader failed");
    }
    return shader;
  }

  function glState(gl) {
    const vert = compile(gl, gl.VERTEX_SHADER, VERTEX);
    let frag;
    let program;
    try {
      frag = compile(gl, gl.FRAGMENT_SHADER, FRAGMENT);
      program = gl.createProgram();
      gl.attachShader(program, vert);
      gl.attachShader(program, frag);
      gl.linkProgram(program);
      if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
        throw new Error(gl.getProgramInfoLog(program) || "Offline globe program failed");
      }
    } catch (error) {
      if (program) gl.deleteProgram(program);
      throw error;
    } finally {
      gl.deleteShader(vert);
      if (frag) gl.deleteShader(frag);
    }
    const texture = gl.createTexture();
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, texture);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.REPEAT);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.R8, 1, 1, 0, gl.RED, gl.UNSIGNED_BYTE, new Uint8Array([0]));
    const uniforms = Object.fromEntries(["viewport", "right", "up", "front", "daylight", "land"]
      .map(name => [name, gl.getUniformLocation(program, name)]));
    return { gl, program, texture, uniforms, viewportLimit: gl.getParameter(gl.MAX_VIEWPORT_DIMS) };
  }

  function localTexture(source, document) {
    if (typeof source !== "string") throw new TypeError("Missing offline terrain asset URL");
    const url = new URL(source, document.baseURI);
    const location = document.location;
    const localOrigin = url.protocol === location.protocol && url.host === location.host;
    const pngData = url.protocol === "data:" && /^data:image\/png[;,]/i.test(source);
    if (!pngData && !localOrigin) throw new Error("Offline terrain must be bundled or same-origin");
    return new Promise((resolve, reject) => {
      const img = document.createElement("img");
      img.onload = () => resolve(img);
      img.onerror = () => reject(new Error("Offline terrain asset could not be loaded"));
      img.src = url.href;
    });
  }

  function scaledImage(img, maxWidth, makeCanvas) {
    if (img.naturalWidth <= maxWidth) return img;
    const canvas = makeCanvas();
    canvas.width = maxWidth;
    canvas.height = Math.max(1, Math.round(img.naturalHeight * maxWidth / img.naturalWidth));
    const ctx = canvas.getContext("2d");
    ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
    return canvas;
  }

  function dimensions(source) {
    return [source.naturalWidth || source.width, source.naturalHeight || source.height];
  }

  function loadGPU(state, img, makeCanvas) {
    const { gl, texture } = state;
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, texture);
    const nativeLimit = gl.getParameter(gl.MAX_TEXTURE_SIZE);
    const source = scaledImage(img, nativeLimit, makeCanvas);
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE);
    // Use an 8-bit red channel like iOS's single-channel grayscale source.
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.R8, gl.RED, gl.UNSIGNED_BYTE, source);
    if (gl.getError() !== gl.NO_ERROR) {
      // Some WebGL drivers disallow RED for a DOM-image source. Keep the
      // RGBA portability fallback bounded so it does not quadruple the memory.
      const compatible = scaledImage(img, Math.min(4096, nativeLimit), makeCanvas);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, compatible);
      if (gl.getError() !== gl.NO_ERROR) throw new Error("Offline terrain texture upload failed");
    }
    gl.generateMipmap(gl.TEXTURE_2D);
    if (gl.getError() === gl.NO_ERROR) gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
  }

  function resizeBacking(canvas, width, height) {
    if (canvas.width !== width) canvas.width = width;
    if (canvas.height !== height) canvas.height = height;
  }

  function softwarePixel(ctx, raster, w, h, c, orientation, previous, daylight) {
    const { right, up, front } = orientation;
    const frame = previous && previous.width === w && previous.height === h ? previous : ctx.createImageData(w, h);
    const data = frame.data, R = Math.min(w,h) * 0.445 * c.zoom;
    // Normalized iOS light direction.
    const inv = 1 / Math.hypot(-.55,.72,.33);
    const sx = -.55 * inv, sy = .72 * inv, sz = .33 * inv;
    const ray = new Float32Array(w);
    const square = new Float32Array(w);
    for (let x = 0; x < w; x++) {
      ray[x] = (x + .5 - w * .5) / R;
      square[x] = ray[x] ** 2;
    }
    const rgb = [.14,.68,.98];
    for (let py = 0; py < h; py++) {
      const y = (h * .5 - py - .5) / R, yy = y * y;
      for (let px = 0; px < w; px++) {
        const x = ray[px], squared = square[px] + yy, i = (py * w + px) * 4;
        let red, green, blue;
        if (squared > 1) {
          const altitude = Math.sqrt(squared) - 1;
          const haze = Math.exp(-altitude * 7) * .2 + Math.exp(-altitude * 53) * .48;
          if (daylight) {
            red = .92 - .32*haze;
            green = .96 - .16*haze;
            blue = 1 - .04*haze;
          } else {
            const glow = haze *
              (.42 + .85 * clamp(sx * x + sy * y, 0, 1));
            const shade = clamp(1 - Math.hypot(x + .7, y - .45) * .4, 0, 1);
            const star = (((px * 73856093) ^ (py * 19349663)) >>> 0) % 1747 === 42 ? .20 : 0;
            red = mix(.015,.027,shade) + rgb[0] * glow + star;
            green = mix(.033,.089,shade) + rgb[1] * glow + star;
            blue = mix(.076,.165,shade) + rgb[2] * glow + star;
          }
        } else {
          const z = Math.sqrt(1 - squared);
          const light = clamp((sx * x + sy * y + sz * z) * .65 + .45, 0, 1);
          const a = right[0] * x + up[0] * y + front[0] * z;
          const b = right[1] * x + up[1] * y + front[1] * z;
          const d = right[2] * x + up[2] * y + front[2] * z;
          const u = fract(.5 + Math.atan2(b,a) / (2 * Math.PI));
          const v = .5 - Math.asin(clamp(d,-1,1)) / Math.PI;
          let terrain = 0, coast = 0;
          if (raster) {
            const tx = u * (raster.width - 1), ty = clamp(v,0,1) * (raster.height - 1);
            const lx = Math.floor(tx), ly = Math.floor(ty), nx = Math.min(lx + 1,raster.width - 1);
            const ny = Math.min(ly + 1,raster.height - 1);
            const row = ly * raster.width, next = ny * raster.width;
            const color = raster.data;
            const a = color[row + lx], b = color[row + nx], c = color[next + lx], d = color[next + nx];
            terrain = mix(mix(a,b,tx-lx),mix(c,d,tx-lx),ty-ly) / 255;
            // A continuous edge response avoids snapping to the nearest mask cell.
            coast = 4 * terrain * (1 - terrain);
          }
          const grid = 1 - smooth(0,.004,Math.min(Math.abs(fract(u*24+.5)-.5),Math.abs(fract(v*12+.5)-.5)));
          const lines = grid * smooth(.05,.40,z);
          if (daylight) {
            const edge = lines*.45 + Math.min(coast, 1);
            const rim = (1-z) ** 3.8;
            red = mix(mix(mix(.46,.76,light),mix(.32,.66,light),terrain) - .08*edge,.24,rim);
            green = mix(mix(mix(.70,.90,light),mix(.59,.82,light),terrain) - .12*edge,.55,rim);
            blue = mix(mix(mix(.84,.98,light),mix(.57,.72,light),terrain) - .12*edge,.76,rim);
          } else {
            const glow = (.21 + .50 * light) * (1-z) ** 3.8 + coast * (.14 + light*.16);
            const rim = smooth(.980,1,squared) * (.33 + light*.55);
            red = mix(mix(.018,.048,light),mix(.05,.10,light),terrain) + .04*lines + rgb[0]*glow + .44*rim;
            green = mix(mix(.048,.185,light),mix(.16,.37,light),terrain) + .08*lines + rgb[1]*glow + .8*rim;
            blue = mix(mix(.116,.288,light),mix(.23,.47,light),terrain) + .10*lines + rgb[2]*glow + rim;
          }
        }
        data[i] = red * 255; data[i+1] = green * 255; data[i+2] = blue * 255; data[i+3] = 255;
      }
    }
    ctx.putImageData(frame,0,0);
    return frame;
  }

  class OfflineGlobeSurface {
    constructor(host, options = {}) {
      if (!host || typeof host.appendChild !== "function") throw new TypeError("An offline globe host is required");
      this.host = host;
      this.document = host.ownerDocument;
      this.daylight = this.document.documentElement?.hasAttribute("data-light-map") ?? false;
      this.onFrame = options.onFrame;
      this.width = 0;
      this.height = 0;
      this.dpr = 1;
      this.camera = DEFAULT_CAMERA;
      this.interactive = false;
      this.destroyed = false;
      this.image = null;
      this.raster = null;
      this.lastFrame = null;
      this.hasTerrain = false;
      this.makeCanvas = () => this.document.createElement("canvas");
      this.canvas = createCanvas(host);
      this.gl = null;
      if (!options.forceSoftware) {
        try {
          this.gl = this.canvas.getContext("webgl2", {
            alpha: false, antialias: false, depth: false, stencil: false, preserveDrawingBuffer: false
          });
        } catch (_error) { /* Disabled by the platform: use Canvas2D. */ }
      }
      this.onContextLost = event => {
        event.preventDefault();
        this._gpu = null;
        this.hasTerrain = false;
        this.switchToSoftware();
        this.draw();
      };
      this.onContextRestored = () => {
        if (this.destroyed || !this.gl) return;
        try {
          this._gpu = glState(this.gl);
          if (this.image) loadGPU(this._gpu, this.image, this.makeCanvas);
          this.hasTerrain = !!this.image;
          if (this.softwareCanvas) this.softwareCanvas.style.display = "none";
          this.canvas.style.display = "block";
          this.mode = "webgl2";
          this.draw();
        } catch (_error) {
          this._gpu = null;
          this.switchToSoftware();
          this.draw();
        }
      };
      if (this.gl) {
        try {
          this._gpu = glState(this.gl);
          this.mode = "webgl2";
        } catch (_error) {
          this.switchToSoftware();
        }
        this.canvas.addEventListener("webglcontextlost", this.onContextLost);
        this.canvas.addEventListener("webglcontextrestored", this.onContextRestored);
      } else {
        this.switchToSoftware();
      }
      this.ready = Promise.resolve(options.textureURL ?? DEFAULT_TEXTURE)
        .then(source => this.destroyed ? null : localTexture(source, this.document))
        .then(img => {
          if (this.destroyed || !img) return false;
          this.image = img;
          if (this._gpu) {
            try {
              loadGPU(this._gpu, img, this.makeCanvas);
              this.hasTerrain = true;
            } catch (_error) {
              this.switchToSoftware();
            }
          } else this.cacheRaster();
          this.draw();
          return this.hasTerrain;
        }, () => false);
    }

    cacheRaster() {
      if (this.raster || !this.image || !this._software) return;
      try {
        const source = scaledImage(this.image, 2048, this.makeCanvas);
        const [width,height] = dimensions(source);
        const canvas = this.makeCanvas();
        canvas.width = width; canvas.height = height;
        const ctx = canvas.getContext("2d", { willReadFrequently: true });
        ctx.drawImage(source, 0, 0);
        const rgba = ctx.getImageData(0,0,width,height).data;
        const data = new Uint8Array(width*height);
        for (let i=0; i<data.length; i++) data[i] = rgba[i*4];
        this.raster = { data, width, height };
        this.hasTerrain = true;
      } catch (_error) {
        this.hasTerrain = false;
      }
    }

    switchToSoftware() {
      if (this._gpu && !this.gl.isContextLost()) {
        this.gl.deleteTexture(this._gpu.texture);
        this.gl.deleteProgram(this._gpu.program);
      }
      this._gpu = null;
      this.mode = "canvas2d";
      if (this.gl) {
        this.canvas.style.display = "none";
        if (!this.softwareCanvas) this.softwareCanvas = createCanvas(this.host);
      } else {
        this.softwareCanvas = this.canvas;
      }
      this.softwareCanvas.style.display = "block";
      this._software = this._software || this.softwareCanvas.getContext("2d", { alpha: false });
      if (!this._software) {
        this.mode = "static";
        this.softwareCanvas.style.background = "var(--globe-placeholder)";
      }
      this.cacheRaster();
      if (this.raster) this.hasTerrain = true;
    }

    resize(width, height, dpr = this.document.defaultView?.devicePixelRatio || 1) {
      const w = Math.max(0, finite(width, 0)), h = Math.max(0, finite(height, 0));
      const scale = Math.max(1, finite(dpr, 1));
      if (this.width === w && this.height === h && this.dpr === scale) return;
      this.width = w; this.height = h; this.dpr = scale;
      this.draw();
    }

    render(camera, { interactive = false } = {}) {
      if (this.destroyed) return;
      const next = normalCamera(camera);
      const old = this.camera;
      if (old.longitude === next.longitude && old.latitude === next.latitude &&
          old.zoom === next.zoom && this.interactive === interactive) return;
      this.camera = next;
      this.interactive = interactive;
      this.draw();
    }

    setLightMode(daylight) {
      if (this.daylight === daylight) return;
      this.daylight = daylight;
      this.draw();
    }

    draw() {
      if (this.destroyed || !(this.width > 0 && this.height > 0)) return;
      const c = this.camera;
      const orientation = basis(c);
      if (this._gpu) {
        const { gl, program, texture, uniforms, viewportLimit: cap } = this._gpu;
        // Keep the same pixel grid across gesture boundaries.
        const fit = Math.min(this.dpr, cap[0] / this.width, cap[1] / this.height);
        const w = Math.max(1, Math.floor(this.width * fit)), h = Math.max(1, Math.floor(this.height * fit));
        resizeBacking(this.canvas, w, h);
        gl.viewport(0,0,w,h);
        gl.useProgram(program);
        gl.uniform4f(uniforms.viewport, w, h, Math.min(w,h)*.445*c.zoom, w/this.width);
        gl.uniform3fv(uniforms.right, orientation.right);
        gl.uniform3fv(uniforms.up, orientation.up);
        gl.uniform3fv(uniforms.front, orientation.front);
        gl.uniform1i(uniforms.daylight, this.daylight ? 1 : 0);
        gl.uniform1i(uniforms.land, 0);
        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_2D, texture);
        gl.drawArrays(gl.TRIANGLES,0,3);
      } else if (this._software) {
        const limit = 680;
        const fit = Math.min(1, limit / Math.max(this.width,this.height));
        const w = Math.max(1, Math.round(this.width * fit)), h = Math.max(1, Math.round(this.height * fit));
        resizeBacking(this.softwareCanvas, w, h);
        this.lastFrame = softwarePixel(this._software, this.raster, w, h, c, orientation, this.lastFrame, this.daylight);
      }
      const rendered = this._gpu ? this.canvas : this._software && this.softwareCanvas;
      if (rendered) this.onFrame?.(rendered, this.interactive);
    }

    destroy() {
      this.destroyed = true;
      this.canvas.removeEventListener("webglcontextlost", this.onContextLost);
      this.canvas.removeEventListener("webglcontextrestored", this.onContextRestored);
      if (this._gpu && !this.gl.isContextLost()) {
        this.gl.deleteTexture(this._gpu.texture);
        this.gl.deleteProgram(this._gpu.program);
      }
      this._gpu = null;
      this.canvas.remove();
      if (this.softwareCanvas && this.softwareCanvas !== this.canvas) this.softwareCanvas.remove();
      this.image = null;
      this.raster = null;
      this.lastFrame = null;
    }
  }

  Object.assign(OfflineGlobeSurface, {
    vector, basis, radius, projectVector, unproject,
    project: (latitude, longitude, camera, width, height) => projectVector(vector(latitude, longitude), camera, width, height)
  });

  if (typeof module !== "undefined" && module.exports) module.exports = OfflineGlobeSurface;
  else global.OfflineGlobeSurface = OfflineGlobeSurface;
})(typeof globalThis !== "undefined" ? globalThis : this);
