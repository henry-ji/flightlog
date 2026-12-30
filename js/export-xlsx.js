/* Offline XLSX export. Inline strings preserve leading zeros and keep notes literal. */
(() => {
  const headers = "日期 航班号 实际承运航司 出发时间 到达时间 出发机场 到达机场 经停机场 机型 注册号 舱位 子舱位代码 座位号 票价 备注".split(" ");
  const upper = value => String(value ?? "").trim().toUpperCase();
  function aircraftCode(value) {
    const name = upper(value);
    if (/ARJ21|C909/.test(name)) return "ARJ";
    if (/A320NEO|A20N/.test(name)) return "20N";
    if (/A321NEO|A21N/.test(name)) return "21N";
    const code = /^[A-Z0-9]{3}$/.test(name) ? name : aircraftShort(name);
    return ({ "32N": "20N", "32Q": "21N", "31N": "19N" })[code] ||
      (/^[A-Z0-9]{3}$/.test(code) ? code : "");
  }
  function time(value) {
    const match = /^(\d{1,2}):?(\d{2})(?::\d{2})?$/.exec(value || "");
    return match ? match[1].padStart(2, "0") + match[2] : "";
  }
  function row(f) {
    const carrier = upper(f.operatingAirline || f.airline);
    return [String(f.date || "").replace(/-/g, ""), upper(f.num).replace(/\s/g, ""),
      /^[A-Z0-9]{2}$/.test(carrier) ? carrier : "",
      time(f.depTime || f.depTimeAct), time(f.arrTime || f.arrTimeAct),
      upper(f.dep), upper(f.arr), upper(f.stopover), aircraftCode(f.aircraft),
      upper(f.reg), tr(f.cabin === "商务舱" ? "公务舱" : f.cabin),
      upper(f.bookingClass), upper(f.seat), f.price, f.note];
  }

  // ZIP STORE records, UTF-8 XML, ASCII part paths. No external libraries or network.
  function archive(parts) {
    const encoder = new TextEncoder(), files = [], directory = [];
    const u16 = n => [n & 255, (n >>> 8) & 255];
    const u32 = n => [...u16(n), ...u16(n >>> 16)];
    let offset = 0, size = 0;
    for (const [path, xml] of Object.entries(parts)) {
      const name = encoder.encode(path), data = encoder.encode(xml);
      let crc = -1;
      for (const byte of data) {
        crc ^= byte;
        for (let bit = 0; bit < 8; bit++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
      }
      const common = [20,0, 0,0, 0,0, 0,0, 33,0, ...u32(~crc), ...u32(data.length),
        ...u32(data.length), ...u16(name.length), 0,0];
      const local = new Uint8Array([80,75,3,4, ...common, ...name]);
      const entry = new Uint8Array([80,75,1,2, 20,0, ...common, ...new Array(10).fill(0), ...u32(offset), ...name]);
      files.push(local, data);
      directory.push(entry);
      offset += local.length + data.length;
      size += entry.length;
    }
    const count = u16(directory.length);
    const end = new Uint8Array([80,75,5,6, 0,0,0,0, ...count, ...count, ...u32(size), ...u32(offset), 0,0]);
    return new Blob([...files, ...directory, end], {type:"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"});
  }
  function escapeText(value) {
    const s = String(value ?? "").replace(/[\x00-\x08\x0b\x0c\x0e-\x1f\ufffe\uffff]/g, "");
    if (s.length > 32767) throw new Error(tr("单元格内容超过 Excel 的 32767 字符限制"));
    return s.replace(/_x([0-9a-f]{4})_/gi, "_x005F_x$1_").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }
  function workbook(flights) {
    const ns = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
    const rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
    const link = (kind, path) => `<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="${rel}/${kind}" Target="${path}"/></Relationships>`;
    const rows = [headers.map(key => tr(key)), ...flights.map(row)].map((values, i) => {
      const cells = values.map((value, j) => {
        if (value == null || value === "") return "";
        const ref = String.fromCharCode(65 + j) + (i + 1);
        if (j === 13 && Number.isFinite(value)) return `<c r="${ref}"><v>${value}</v></c>`;
        return `<c r="${ref}" t="inlineStr"><is><t xml:space="preserve">${escapeText(value)}</t></is></c>`;
      });
      return `<row r="${i+1}">${cells.join("")}</row>`;
    }).join("");
    return archive({
      "[Content_Types].xml": `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>`,
      "_rels/.rels": link("officeDocument","xl/workbook.xml"),
      "xl/workbook.xml": `<workbook xmlns="${ns}" xmlns:r="${rel}"><sheets><sheet name="${tr("我的行程")}" sheetId="1" r:id="rId1"/></sheets></workbook>`,
      "xl/_rels/workbook.xml.rels": link("worksheet","worksheets/sheet1.xml"),
      "xl/worksheets/sheet1.xml": `<worksheet xmlns="${ns}"><dimension ref="A1:O${flights.length+1}"/><cols><col min="1" max="2" width="14" customWidth="1"/><col min="3" max="3" width="19" customWidth="1"/><col min="4" max="14" width="15" customWidth="1"/><col min="15" max="15" width="45" customWidth="1"/></cols><sheetData>${rows}</sheetData></worksheet>`
    });
  }

  $("btn-export-xlsx").addEventListener("click", async () => {
    try {
      const flights = state.flights;
      if (!flights.length) return toast(tr("暂无可导出的航班"), "info");
      const missing = flights.findIndex(f => !upper(f.dep) || !upper(f.arr));
      if (missing !== -1) throw new Error(tr("第 {0} 条记录缺少出发或到达机场", missing+1));
      const blob = workbook(flights);
      const name = "FlightLog-" + new Date().toISOString().slice(0,10) + ".xlsx";
      if (window.flightlogNative?.exportExcel) {
        const bytes = new Uint8Array(await blob.arrayBuffer());
        let binary = "";
        for (let i=0; i<bytes.length; i+=16384) binary += String.fromCharCode(...bytes.subarray(i,i+16384));
        if (await window.flightlogNative.exportExcel(name, btoa(binary)) === false) return;
      } else {
        const a = document.createElement("a");
        a.href = URL.createObjectURL(blob);
        a.download = name;
        document.body.append(a);
        a.click();
        a.remove();
        setTimeout(() => URL.revokeObjectURL(a.href), 30000);
      }
      toast(tr("已生成 Excel，共 {0} 段航程", flights.length), "success");
    } catch (error) { toast(tr("Excel 导出失败：") + (error.message || error), "error"); }
  });
})();
