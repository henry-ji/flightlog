"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const Globe = require("../js/offline-globe-surface.js");

const angularDifference = (a,b) => ((a-b+180)%360+360)%360-180;
const near = (a,b,tolerance=1e-7) => assert.ok(Math.abs(a-b) < tolerance, String(a)+" != "+String(b));

test("projection is centered, north-up, and hides the far side", () => {
  const camera = { latitude:0, longitude:0, zoom:1 };
  const width=1200, height=800;
  const center=Globe.project(0,0,camera,width,height);
  near(center.x,600); near(center.y,400);
  assert.equal(center.visible,true);
  assert.ok(Globe.project(25,0,camera,width,height).y<400);
  assert.ok(Globe.project(0,25,camera,width,height).x>600);
  assert.equal(Globe.project(0,180,camera,width,height).visible,false);
  assert.equal(Globe.unproject(0,0,camera,width,height),null);
});

test("cached camera basis matches the direct route projection", () => {
  const camera={longitude:108,latitude:31,zoom:4};
  const expected=Globe.project(22.31,113.91,camera,900,720);
  assert.deepEqual(Globe.projectVector(Globe.vector(22.31,113.91),camera,900,720,Globe.basis(camera)),expected);
});

test("visible positions round-trip across the date line, poles, and at deep zoom", () => {
  const cases=[
    {longitude:179,latitude:55,zoom:1},
    {longitude:-179,latitude:-70,zoom:25},
    {longitude:50,latitude:89,zoom:100},
    {longitude:0,latitude:90,zoom:1}
  ];
  for (const camera of cases) {
    let checked=0;
    for (let latitude=-84;latitude<=84;latitude+=7) {
      for (let longitude=-180;longitude<180;longitude+=11) {
        const p=Globe.project(latitude,longitude,camera,900,600);
        if (!p.visible) continue;
        const restored=Globe.unproject(p.x,p.y,camera,900,600);
        assert.ok(restored);
        // Orthographic inversion is ill-conditioned exactly on the horizon.
        // Ten-millionths of a degree is still far below one display pixel.
        near(restored.latitude,latitude,1e-5);
        near(angularDifference(restored.longitude,longitude),0,1e-5);
        checked++;
      }
    }
    assert.ok(checked>200);
  }
});

test("camera zoom radius tracks the native iOS clamp", () => {
  near(Globe.radius({zoom:999},300,100),100*.445*110);
  near(Globe.radius({zoom:0.01},100,300),100*.445*.72);
});
