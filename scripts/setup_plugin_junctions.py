import json
import os
import subprocess
import sys

script_dir = os.path.dirname(os.path.abspath(__file__))
repo_root = os.path.abspath(os.path.join(script_dir, '..'))
app_dir = os.path.join(repo_root, 'app')

plugins_file = os.path.join(app_dir, '.flutter-plugins-dependencies')
if not os.path.exists(plugins_file):
    print(f'Plugins file not found at {plugins_file}')
    sys.exit(0)

with open(plugins_file, 'r', encoding='utf-8') as f:
    d = json.load(f)

symlinks_dir = os.path.join(app_dir, 'windows', 'flutter', 'ephemeral', '.plugin_symlinks')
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
