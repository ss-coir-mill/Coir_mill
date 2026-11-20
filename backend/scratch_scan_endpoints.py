import os
import re
import glob

base_dir = os.path.dirname(os.path.abspath(__file__))
router_files = glob.glob(os.path.join(base_dir, "routers", "*.py"))
print(f"Scanning {len(router_files)} router files...")

endpoint_pattern = re.compile(r'@router\.(get|post|put|delete|patch)\(\s*["\']([^"\']+)["\'](.*?\))\s*\ndef\s+([a-zA-Z0-9_]+)\s*\((.*?)\):', re.DOTALL)

all_endpoints = []
for rf in sorted(router_files):
    if "__init__" in rf:
        continue
    with open(rf, "r", encoding="utf-8") as f:
        content = f.read()

    matches = endpoint_pattern.findall(content)
    for method, path, extra, func_name, params in matches:
        has_auth = "auth.get_current_user" in params or "get_current_user" in params
        has_rbac = "require_permission" in params or "RBACService" in content[content.find(f"def {func_name}"):content.find(f"def {func_name}")+1000]
        perm_match = re.search(r'require_permission\(\s*["\']([^"\']+)["\']\s*,\s*["\']([^"\']+)["\']', params)
        perm_str = f"{perm_match.group(1)}.{perm_match.group(2)}" if perm_match else "None"
        
        all_endpoints.append({
            "file": rf,
            "method": method.upper(),
            "path": path,
            "function": func_name,
            "has_auth": has_auth,
            "has_rbac": has_rbac,
            "required_permission": perm_str
        })

print(f"Total API endpoints discovered: {len(all_endpoints)}")

# Group by router file
from collections import defaultdict
by_file = defaultdict(list)
for ep in all_endpoints:
    by_file[ep["file"]].append(ep)

print("\n--- ENDPOINTS BY ROUTER FILE ---")
for rf, eps in sorted(by_file.items()):
    with_rbac = sum(1 for e in eps if e["required_permission"] != "None")
    with_auth = sum(1 for e in eps if e["has_auth"])
    print(f"  {rf}: {len(eps)} endpoints (With Auth: {with_auth}, With Granular RBAC: {with_rbac})")

import json
with open("scratch_endpoints_inventory.json", "w", encoding="utf-8") as f:
    json.dump(all_endpoints, f, indent=2)

print("\nSaved scratch_endpoints_inventory.json successfully!")
