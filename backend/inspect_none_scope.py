import json

with open("scratch_audit_dump.json", "r", encoding="utf-8") as f:
    data = json.load(f)

perms = data["permissions"]
none_scope = [p for p in perms if not p["scope"] or p["scope"] == "None"]
print(f"Total permissions with None scope: {len(none_scope)}")
for p in none_scope:
    print(f"  ID: {p['id']}, code: '{p['permission_code']}', module: '{p['module']}', action: '{p['action']}', name: '{p['name']}'")
