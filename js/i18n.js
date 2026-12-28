"use strict";

// Language is a device preference. Keep it out of flight records and sync settings.
const languageKey = "flightlog.language";
const languagePicker = document.getElementById("language");
function resolveLanguage(choice, system) {
  if (choice === "en" || choice === "zh-Hans") return choice;
  return /^zh(?:[-_]|$)/i.test(system) ? "zh-Hans" : "en";
}
function isEnglish() { return document.documentElement.lang === "en"; }

function tr(key, ...values) {
  if (key == null) return "";
  const dictionary = values[0] === 1 && Object.hasOwn(EN_ONE, key) ? EN_ONE : EN;
  const text = isEnglish() && Object.hasOwn(dictionary, key) ? dictionary[key] : key;
  if (!values.length) return text;
  return text.replace(/\{(\d+)\}/g, (_, index) => values[index]);
}

// Capture only static interface text before the first render. Never translate user content.
const interfaceLabels = [];
function bindLabel(node, property) {
  const source = node[property];
  const key = source.trim();
  if (Object.hasOwn(EN, key)) {
    interfaceLabels.push(() => { node[property] = source.replace(key, () => tr(key)); });
  }
}
const labelWalker = document.createTreeWalker(document, NodeFilter.SHOW_TEXT);
while (labelWalker.nextNode()) bindLabel(labelWalker.currentNode, "nodeValue");
for (const element of document.querySelectorAll("[title],[aria-label],[placeholder],[alt]")) {
  for (const attr of element.attributes) {
    if (["title", "aria-label", "placeholder", "alt"].includes(attr.name)) bindLabel(attr, "value");
  }
}

function applyLanguage(choice) {
  const input = [...languagePicker.querySelectorAll("input")].find(el => el.value === choice);
  (input || languagePicker.querySelector("input")).checked = true;
  const system = window.flightlogNative?.systemLanguage || navigator.languages?.[0] || navigator.language;
  document.documentElement.lang = resolveLanguage(choice, system);
  for (const update of interfaceLabels) update();
}

let initialLanguage = "auto";
try { initialLanguage = localStorage.getItem(languageKey) || "auto"; } catch { /* session only */ }
applyLanguage(initialLanguage);
