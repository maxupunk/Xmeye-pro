import json, os, subprocess

with open('app/.flutter-plugins-dependencies', 'r', encoding='utf-8') as f:
    d = json.load(f)

symlinks_dir = os.path.abspath('app/windows/flutter/ephemeral/.plugin_symlinks')
os.makedirs(symlinks_dir, exist_ok=True)

for plugin in d.get('plugins', {}).get('windows', []):
    name = plugin['name']
    path = os.path.abspath(plugin['path'])
    link_path = os.path.join(symlinks_dir, name)
    print(f'Creating junction for {name}: {link_path} -> {path}')
    if os.path.exists(link_path):
        subprocess.run(f'cmd /c rmdir "{link_path}"', shell=True)
    cmd = f'cmd /c mklink /J "{link_path}" "{path}"'
    subprocess.run(cmd, shell=True, check=True)

print('All Windows plugin junctions created successfully!')

