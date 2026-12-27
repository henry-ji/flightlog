import hashlib, json, os, pathlib, subprocess
repo = 'henry-ji/flightlog'
tag = 'v2.0.0'
base = 'repos/'+repo+'/releases'
def api(path, *args):
    return json.loads(subprocess.check_output(['gh', 'api', path, *args]))
files = {p.name: 'sha256:'+hashlib.sha256(p.read_bytes()).hexdigest() for p in pathlib.Path('.').glob('FlightLog-2.0.0-*')}
if len(files) != 4:
    raise ValueError('Expected all four release files')
releases = api(base)
matches = [r for r in releases if r['draft'] and (r['tag_name']==tag or r['name'].startswith('航迹 FlightLog v2.0.0 ·'))]
if len(matches)!=1 or any(r['tag_name']==tag and not r['draft'] for r in releases):
    raise ValueError('Expected exactly one v2.0.0 draft')
draft = matches[0]
if not draft['body'] or not draft['name'].startswith('航迹 FlightLog v2.0.0') or draft['prerelease']:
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
