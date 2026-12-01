#!/usr/bin/env python3
"""航迹 FlightLog 本地服务：静态页面 + 磁盘持久化 API（仅绑定 127.0.0.1）。
数据文件 data/flightlog.json，设置 data/settings.json；
每次写入先落临时文件并 fsync，再原子替换，旧版本自动备份到 data/backups/。"""
import http.server
import json
import os
import re
import tempfile
import datetime
import urllib.request
import urllib.error
import ssl
import hashlib

# Kiwi 对未收录代码返回灰色飞机占位图（200），需拒收以回退到二字码徽标
PLACEHOLDER_MD5 = {"c5749468ef41070431eafcf3762fcc85"}

try:
    import certifi
    SSL_CTX = ssl.create_default_context(cafile=certifi.where())
except Exception:
    SSL_CTX = ssl.create_default_context(cafile="/etc/ssl/cert.pem")

ROOT = os.path.dirname(os.path.abspath(__file__))
DATA_DIR = os.path.join(ROOT, "data")
BACKUP_DIR = os.path.join(DATA_DIR, "backups")
FILES = {
    "data": os.path.join(DATA_DIR, "flightlog.json"),
    "settings": os.path.join(DATA_DIR, "settings.json"),
    # 仅本机：GitHub PAT 等凭据，绝不进入同步与导出
    "local": os.path.join(DATA_DIR, "local.json"),
}
MAX_BODY = 20 * 1024 * 1024
MAX_BACKUPS = 40
API_RE = re.compile(r"/api/(data|settings|local)")

# 飞常准 MCP 网关（streamable HTTP）：一年前的历史航班由此查询
VF_MCP_URL = "https://c-gw.variflight.com/chat_message/mcp/api"
VF_NUM_RE = re.compile(r"[A-Z0-9]{2}[0-9]{1,4}[A-Z]?")
VF_DATE_RE = re.compile(r"\d{4}-\d{2}-\d{2}")
# 额度耗尽信号：网关以 403 或错误文本（余额/额度/积分不足）表达，前端据此回退 AeroDataBox
VF_QUOTA_RE = re.compile(r"余额|额度|积分|欠费|不足|balance|credit|quota|insufficient|payment", re.I)
VF_INIT = {"jsonrpc": "2.0", "id": 1, "method": "initialize",
           "params": {"protocolVersion": "2025-03-26", "capabilities": {},
                      "clientInfo": {"name": "flightlog", "version": "1.0"}}}


class VfHttpError(Exception):
    def __init__(self, code, body):
        self.code = code
        self.body = body


def vf_rpc(payload, key, session=None, timeout=35):
    headers = {"Content-Type": "application/json",
               "Accept": "application/json, text/event-stream",
               "Authorization": "Bearer " + key}
    if session:
        headers["Mcp-Session-Id"] = session
    req = urllib.request.Request(VF_MCP_URL, data=json.dumps(payload).encode(),
                                 headers=headers, method="POST")
    with urllib.request.urlopen(req, timeout=timeout, context=SSL_CTX) as r:
        body = r.read(2 * 1024 * 1024)
        ctype = r.headers.get("Content-Type", "")
        sid = r.headers.get("Mcp-Session-Id")
    if "text/event-stream" in ctype:
        msg = None
        for line in body.decode("utf-8", "replace").splitlines():
            if line.startswith("data:"):
                try:
                    cand = json.loads(line[5:].strip())
                except Exception:
                    continue
                if isinstance(cand, dict) and ("result" in cand or "error" in cand):
                    msg = cand
        return msg, sid
    return (json.loads(body) if body.strip() else None), sid


def vf_call(payload, key):
    """无状态直调；网关若要求会话则补 initialize 握手后重试一次。"""
    try:
        msg, _ = vf_rpc(payload, key)
    except urllib.error.HTTPError as e:
        body = e.read(65536).decode("utf-8", "replace")
        if e.code in (400, 404, 406) and "session" in body.lower():
            msg = vf_session_call(payload, key)
        else:
            raise VfHttpError(e.code, body)
    if msg and "error" in msg and "session" in json.dumps(msg["error"]).lower():
        msg = vf_session_call(payload, key)
    return msg


def vf_session_call(payload, key):
    _, sid = vf_rpc(VF_INIT, key)
    try:
        vf_rpc({"jsonrpc": "2.0", "method": "notifications/initialized"}, key, sid)
    except Exception:
        pass
    msg, _ = vf_rpc(payload, key, sid)
    return msg


def atomic_write(path, obj):
    os.makedirs(DATA_DIR, exist_ok=True)
    text = json.dumps(obj, ensure_ascii=False, indent=2) + "\n"
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            old = f.read()
        if old != text:
            os.makedirs(BACKUP_DIR, exist_ok=True)
            stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
            name = os.path.basename(path).replace(".json", "")
            bak = os.path.join(BACKUP_DIR, f"{name}-{stamp}.json")
            n = 0
            while os.path.exists(bak):
                n += 1
                bak = os.path.join(BACKUP_DIR, f"{name}-{stamp}-{n}.json")
            with open(bak, "w", encoding="utf-8") as f:
                f.write(old)
            backups = sorted(
                f for f in os.listdir(BACKUP_DIR) if f.startswith(name + "-")
            )
            for stale in backups[:-MAX_BACKUPS]:
                os.remove(os.path.join(BACKUP_DIR, stale))
    fd, tmp = tempfile.mkstemp(dir=DATA_DIR, suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.remove(tmp)
        raise
    dfd = os.open(DATA_DIR, os.O_RDONLY)
    try:
        os.fsync(dfd)
    finally:
        os.close(dfd)


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=ROOT, **kwargs)

    def end_headers(self):
        self.send_header("Cache-Control", "no-store, must-revalidate")
        self.send_header("Pragma", "no-cache")
        super().end_headers()

    def _json(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        m = API_RE.fullmatch(self.path.split("?")[0])
        if m:
            path = FILES[m.group(1)]
            if not os.path.exists(path):
                return self._json(404, {"error": "file not found"})
            try:
                with open(path, encoding="utf-8") as f:
                    obj = json.load(f)
            except Exception as e:
                return self._json(500, {"error": f"read failed: {e}"})
            return self._json(200, obj)
        return super().do_GET()

    def do_PUT(self):
        m = API_RE.fullmatch(self.path.split("?")[0])
        if not m:
            return self._json(404, {"error": "unknown endpoint"})
        try:
            n = int(self.headers.get("Content-Length", 0))
            if n <= 0 or n > MAX_BODY:
                return self._json(400, {"error": "invalid body length"})
            obj = json.loads(self.rfile.read(n))
        except Exception as e:
            return self._json(400, {"error": f"bad json: {e}"})
        kind = m.group(1)
        if kind == "data":
            if not isinstance(obj, dict) or not isinstance(obj.get("flights"), list):
                return self._json(400, {"error": "flights must be a list"})
            if not isinstance(obj.get("customAirports", {}), dict):
                return self._json(400, {"error": "customAirports must be an object"})
            if not isinstance(obj.get("customAirlines", {}), dict):
                return self._json(400, {"error": "customAirlines must be an object"})
            if not isinstance(obj.get("airlineColors", {}), dict):
                return self._json(400, {"error": "airlineColors must be an object"})
            if not isinstance(obj.get("airlineColors2", {}), dict):
                return self._json(400, {"error": "airlineColors2 must be an object"})
            obj.setdefault("customAirports", {})
            obj.setdefault("customAirlines", {})
            obj.setdefault("airlineColors", {})
            obj.setdefault("airlineColors2", {})
        elif not isinstance(obj, dict):
            return self._json(400, {"error": "settings must be an object"})
        try:
            atomic_write(FILES[kind], obj)
        except Exception as e:
            return self._json(500, {"error": f"write failed: {e}"})
        return self._json(200, {
            "ok": True,
            "savedAt": datetime.datetime.now().isoformat(timespec="seconds"),
            "file": os.path.relpath(FILES[kind], ROOT),
        })

    def do_POST(self):
        if self.path.split("?")[0] == "/api/logo-fetch":
            try:
                n = int(self.headers.get("Content-Length", 0))
                obj = json.loads(self.rfile.read(n))
                code = str(obj.get("code", "")).upper()
            except Exception as e:
                return self._json(400, {"ok": False, "error": f"bad json: {e}"})
            if not re.fullmatch(r"[A-Z0-9]{2}", code):
                return self._json(400, {"ok": False, "error": "invalid code"})
            dest = os.path.join(ROOT, "vendor", "airlines", code + ".png")
            if os.path.exists(dest):
                return self._json(200, {"ok": True, "cached": True})
            try:
                with urllib.request.urlopen(
                    f"https://images.kiwi.com/airlines/64x64/{code}.png", timeout=10, context=SSL_CTX
                ) as r:
                    blob = r.read(300 * 1024)
                if not blob.startswith(b"\x89PNG\r\n\x1a\n"):
                    return self._json(200, {"ok": False, "error": "not a png"})
                if hashlib.md5(blob).hexdigest() in PLACEHOLDER_MD5:
                    return self._json(200, {"ok": False, "error": "placeholder logo"})
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                fd, tmp = tempfile.mkstemp(dir=os.path.dirname(dest), suffix=".tmp")
                with os.fdopen(fd, "wb") as f:
                    f.write(blob)
                os.replace(tmp, dest)
            except Exception as e:
                return self._json(200, {"ok": False, "error": str(e)})
            return self._json(200, {"ok": True, "file": f"vendor/airlines/{code}.png"})
        if self.path.split("?")[0] == "/api/lookup-vf":
            try:
                n = int(self.headers.get("Content-Length", 0))
                obj = json.loads(self.rfile.read(n))
            except Exception as e:
                return self._json(400, {"ok": False, "error": f"bad json: {e}"})
            key = str(obj.get("key", "")).strip()
            if not key or len(key) > 200:
                return self._json(400, {"ok": False, "error": "请先在「设置」中填入飞常准 MCP Key"})
            probe = bool(obj.get("probe"))
            num = str(obj.get("num", "")).upper().replace(" ", "")
            date = str(obj.get("date", ""))
            if not probe and (not VF_NUM_RE.fullmatch(num) or not VF_DATE_RE.fullmatch(date)):
                return self._json(400, {"ok": False, "error": "航班号或日期格式不正确"})
            payload = ({"jsonrpc": "2.0", "id": 1, "method": "tools/list"} if probe else
                       {"jsonrpc": "2.0", "id": 2, "method": "tools/call",
                        "params": {"name": "getFlightStatus",
                                   "arguments": {"fnum": num, "date": date}}})
            try:
                msg = vf_call(payload, key)
            except VfHttpError as e:
                if e.code == 401:
                    return self._json(200, {"ok": False, "error": "飞常准 Key 无效：请在「设置」中核对 MCP Key（mcp.variflight.com 控制台创建）"})
                if e.code in (402, 403):
                    return self._json(200, {"ok": False, "quota": True, "error": "飞常准账户余额不足或 Key 已停用：请前往 mcp.variflight.com 控制台检查"})
                return self._json(200, {"ok": False, "error": f"飞常准请求失败（HTTP {e.code}）"})
            except urllib.error.HTTPError as e:
                return self._json(200, {"ok": False, "error": f"飞常准请求失败（HTTP {e.code}）"})
            except Exception as e:
                return self._json(200, {"ok": False, "error": f"无法连接飞常准：{e}"})
            if not msg:
                return self._json(200, {"ok": False, "error": "飞常准返回为空，请重试"})
            if "error" in msg:
                emsg = str(msg["error"].get("message") or msg["error"])
                return self._json(200, {"ok": False, "quota": bool(VF_QUOTA_RE.search(emsg)), "error": emsg})
            res = msg.get("result") or {}
            if probe:
                tools = res.get("tools") or []
                return self._json(200, {"ok": True, "tools": [t.get("name") for t in tools]})
            text = next((c.get("text") for c in (res.get("content") or [])
                         if c.get("type") == "text"), "")
            if res.get("isError") or text.startswith("Error executing tool"):
                return self._json(200, {"ok": False, "quota": bool(VF_QUOTA_RE.search(text)),
                                        "error": text or "飞常准工具执行失败"})
            # 网关把数据放在 structuredContent；text 仅是一行摘要
            data = res.get("structuredContent")
            if data is None:
                if not text:
                    return self._json(200, {"ok": False, "error": "飞常准返回为空，请重试"})
                try:
                    data = json.loads(text)
                except Exception:
                    return self._json(200, {"ok": False, "error": "飞常准返回数据无法解析"})
            return self._json(200, {"ok": True, "payload": data})
        if self.path.split("?")[0] == "/api/airport-vf":
            try:
                n = int(self.headers.get("Content-Length", 0))
                obj = json.loads(self.rfile.read(n))
            except Exception as e:
                return self._json(400, {"ok": False, "error": f"bad json: {e}"})
            key = str(obj.get("key", "")).strip()
            if not key or len(key) > 200:
                return self._json(400, {"ok": False, "error": "请先在「设置」中填入飞常准 MCP Key"})
            code = str(obj.get("code", "")).upper().strip()
            if not re.fullmatch(r"[A-Z0-9]{3}", code):
                return self._json(400, {"ok": False, "error": "机场三字码格式不正确"})
            payload = {"jsonrpc": "2.0", "id": 3, "method": "tools/call",
                       "params": {"name": "getAirportInfoByCode", "arguments": {"code": code}}}
            try:
                msg = vf_call(payload, key)
            except VfHttpError as e:
                if e.code == 401:
                    return self._json(200, {"ok": False, "error": "飞常准 Key 无效：请在「设置」中核对 MCP Key"})
                if e.code in (402, 403):
                    return self._json(200, {"ok": False, "quota": True, "error": "飞常准账户余额不足或 Key 已停用"})
                return self._json(200, {"ok": False, "error": f"飞常准请求失败（HTTP {e.code}）"})
            except Exception as e:
                return self._json(200, {"ok": False, "error": f"无法连接飞常准：{e}"})
            if not msg:
                return self._json(200, {"ok": False, "error": "飞常准返回为空，请重试"})
            if "error" in msg:
                emsg = str(msg["error"].get("message") or msg["error"])
                return self._json(200, {"ok": False, "quota": bool(VF_QUOTA_RE.search(emsg)), "error": emsg})
            res = msg.get("result") or {}
            text = next((c.get("text") for c in (res.get("content") or [])
                         if c.get("type") == "text"), "")
            if res.get("isError") or text.startswith("Error executing tool"):
                return self._json(200, {"ok": False, "quota": bool(VF_QUOTA_RE.search(text)),
                                        "error": text or "飞常准工具执行失败"})
            data = res.get("structuredContent")
            if data is None:
                try:
                    data = json.loads(text)
                except Exception:
                    return self._json(200, {"ok": False, "error": "飞常准返回数据无法解析"})
            return self._json(200, {"ok": True, "payload": data})
        return self._json(404, {"error": "unknown endpoint"})

    def log_message(self, fmt, *args):
        if self.path.startswith("/api/"):
            super().log_message(fmt, *args)


if __name__ == "__main__":
    http.server.ThreadingHTTPServer.allow_reuse_address = True
    os.makedirs(DATA_DIR, exist_ok=True)
    print("FlightLog serving on http://127.0.0.1:8321 (data dir: %s)" % DATA_DIR, flush=True)
    http.server.ThreadingHTTPServer(("127.0.0.1", 8321), Handler).serve_forever()