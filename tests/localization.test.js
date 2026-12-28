"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const read = name => fs.readFileSync(path.join(__dirname, "..", name), "utf8");
const web = vm.runInNewContext(read("js/en.js") + "\nEN");
const ios = Object.fromEntries(read("ios/FlightLog/en.lproj/Localizable.strings")
  .split("\n").filter(line => line.startsWith('"')).map(line => {
    const [key, value] = line.slice(0, -1).split(" = ");
    return [JSON.parse(key), JSON.parse(value)];
  }));
const han = /[\u4e00-\u9fff]/;
const slots = text => (text.match(/\{\d+\}/g) || []).sort();

test("English translations retain all format arguments", () => {
  for (const catalog of [web, ios]) {
    for (const [key, value] of Object.entries(catalog)) {
      assert.deepEqual(slots(value), slots(key), key);
      assert.doesNotMatch(value, han, key);
    }
  }
});

test("both platforms localize the built-in airports and airlines", () => {
  const {airports, airlines} = JSON.parse(read("ios/FlightLog/Catalog.json"));
  for (const item of [...Object.values(airports), ...Object.values(airlines)]) {
    for (const field of ["city", "name", "short", "country"]) {
      const key = item[field];
      if (key && han.test(key)) {
        assert.ok(web[key], key);
        assert.equal(ios[key], web[key], key);
      }
    }
  }
});

test("literal interface keys have English translations", () => {
  for (const dir of ["js", "ios/FlightLog", "ios/FlightLog/Core", "ios/FlightLog/Views"]) {
    const pc = dir === "js";
    for (const name of fs.readdirSync(path.join(__dirname, "..", dir))) {
      if (!name.endsWith(pc ? ".js" : ".swift")) continue;
      const source = read(dir + "/" + name);
      for (const [,key] of source.matchAll(pc ? /\btr\("([^"]+)"/g : /\bL\("([^"]+)"/g)) {
        if (han.test(key)) assert.ok(Object.hasOwn(pc ? web : ios, key), name + ": " + key);
      }
    }
  }
});
