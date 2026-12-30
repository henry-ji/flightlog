"use strict";
(() => {
  const invoke = (command, args) => window.__TAURI__.core.invoke(command, args);
  const save = (name, content) => invoke("export_file", {name, content});
  window.flightlogNative = Object.freeze({
    recoverPendingWrites: true,
    systemLanguage: navigator.languages?.[0] || navigator.language,
    read: async channel => ({text: await invoke("read", {channel})}),
    async write(channel, text) {
      try {
        await invoke("write", {channel, text});
        return {ok:true, savedAt:new Date().toISOString()};
      } catch (error) { return {ok:false, error:String(error)}; }
    },
    fetch: req => invoke("request", {req}),
    getOfflineLandMask: () => "ios/FlightLog/LandMask.png",
    exportExcel: save,
    exportJson: save
  });
})();
