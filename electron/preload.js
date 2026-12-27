const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("flightlogNative", {
  read: ch => ipcRenderer.invoke("fl:read", ch),
  write: (ch, text) => ipcRenderer.invoke("fl:write", ch, text),
  fetch: req => ipcRenderer.invoke("fl:fetch", req),
  getOfflineLandMask: () => ipcRenderer.invoke("fl:offline-land-mask")
});