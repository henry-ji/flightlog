const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("flightlogNative", {
  systemLanguage: process.argv.find(arg => arg.startsWith("--flightlog-language="))?.split("=")[1],
  read: ch => ipcRenderer.invoke("fl:read", ch),
  write: (ch, text) => ipcRenderer.invoke("fl:write", ch, text),
  fetch: req => ipcRenderer.invoke("fl:fetch", req),
  getOfflineLandMask: () => ipcRenderer.invoke("fl:offline-land-mask")
});