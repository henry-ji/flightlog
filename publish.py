import hashlib, json, os, pathlib, subprocess
repo = 'henry-ji/flightlog'
tag = 'v2.0.0'
base = 'repos/'+repo+'/releases'
def api(path, *args):
    return json.loads(subprocess.check_output(['gh', 'api', path, *args]))
files = {p.name: 'sha256:'+hashlib.sha256(p.read_bytes()).hexdigest() for p in pathlib.Path('.').glob('FlightLog-2.0.0-*')}
if len(files) != 4:
    raise ValueError('Expected all four release files')
releases = api(base+'?per_page=100')
title = '航迹 FlightLog v2.0.0 · 原生 iOS 与离线地球'
draft_tag = 'untagged-b2c2b71fae69a972e7df'
print('Release count', len(releases), 'drafts', sum(r['draft'] for r in releases), flush=True)
matches = [r for r in releases if r['draft'] and (r['tag_name'] in (tag,draft_tag) or r.get('name')==title)]
if any(r['tag_name']==tag and not r['draft'] for r in releases):
    raise ValueError('v2.0.0 is already published')
if not matches:
    data=api('graphql','-f','query={repository(owner:"henry-ji",name:"flightlog"){releases(first:50){nodes{databaseId name tagName isDraft}}}}')
    nodes=data['data']['repository']['releases']['nodes']
    matches=[api(base+'/'+str(n['databaseId'])) for n in nodes if n['isDraft'] and (n['tagName'] in (tag,draft_tag) or n['name']==title)]
    print('GraphQL matches',len(matches),flush=True)
if not matches and not any(r['draft'] for r in releases):
    body="""## 主要更新

- **原生 iOS 界面**。通过底栏切换地图、日志和总结。登机牌样式的航班详情可查看当地起降时间、跨日与延误信息。
- **离线地球**。iOS、macOS 和 PC 浏览器共用本地海陆纹理，离线也能旋转地球、缩放和查看航线。
- **地图航班侧栏**。桌面端点击机场查看进出港航班，点击航线查看两地往返记录。列表跟随航司筛选，返回时保留滚动位置。地图和日志共用液态玻璃详情卡片。
- **数据管理**。支持导出 Excel 行程。iOS 新增本机备份恢复，新保存的同步和查询凭据使用系统钥匙串。

## 下载与升级

- **macOS 11 及以上，Apple Silicon**。下载 DMG 或 mac-arm64.zip，应用未签名。
- **iOS 16 及以上**。IPA 未签名，需自行签名后安装，也可使用 Xcode 从源码构建。
- **PC 浏览器**。解压 pc-browser.zip，使用 Python 3 运行 `serve.py`，访问 http://127.0.0.1:8321 。

升级前建议导出 JSON 备份，尤其是在更换 iOS 签名或应用标识时。浏览器版升级请保留原有的 `data` 目录。"""
    matches=[api(base,'-X','POST','-f','tag_name='+tag,'-f','name='+title,'-f','body='+body,'-F','draft=true','-f','target_commitish=75a6b7724d768fa38b9ad43721e752b0f123d3bf')]
if len(matches)!=1:
    raise ValueError('Expected exactly one v2.0.0 draft')
draft = matches[0]
if not draft['body'] or draft['name']!=title or draft['prerelease']:
    raise ValueError('Unexpected draft metadata')
url = base+'/'+str(draft['id'])
print('Found the v2.0.0 draft', draft['id'], flush=True)
existing = {a['name']:a.get('digest') for a in draft['assets']}
if not existing.items() <= files.items():
    raise ValueError('Unexpected draft assets')
for name in sorted(files):
    if name not in existing:
        print('Uploading',name,flush=True)
        asset = api('https://uploads.github.com/'+url+'/assets?name='+name, '-X','POST','-H','Content-Type: application/octet-stream','--input',name)
        if asset['state']!='uploaded': raise ValueError('Upload failed')
current = api(url)
if not current['draft'] or current['body']!=draft['body'] or {a['name']:a.get('digest') for a in current['assets']}!=files:
    raise ValueError('Draft or checksums differ')
published = api(url, '-X','PATCH','-f','tag_name='+tag, '-F','draft=false','-F','prerelease=false','-f','make_latest=true')
print(published['html_url'])
