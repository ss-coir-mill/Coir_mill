import json
from collections import Counter, defaultdict

with open("scratch_audit_dump.json", "r", encoding="utf-8") as f:
    data = json.load(f)

perms = data["permissions"]
roles = data["roles"]
users = data["users"]

print(f"Total permissions: {len(perms)}")
print(f"Total roles: {len(roles)}")
print(f"Total users: {len(users)}")

modules = Counter(p["module"] for p in perms)
print("\n--- PERMISSIONS COUNT PER MODULE ---")
for mod, count in modules.most_common():
    print(f"  {mod}: {count}")

actions = Counter(p["action"] for p in perms)
print("\n--- PERMISSIONS COUNT PER ACTION ---")
for act, count in actions.most_common():
    print(f"  {act}: {count}")

scopes = Counter(p["scope"] for p in perms)
print("\n--- PERMISSIONS COUNT PER SCOPE ---")
for sc, count in scopes.most_common():
    print(f"  {sc}: {count}")

# Check for duplicates or missing codes
codes = Counter(p["permission_code"] for p in perms)
dup_codes = {c: count for c, count in codes.items() if count > 1 and c is not None}
print(f"\nDuplicate permission codes count: {len(dup_codes)}")
for c, count in dup_codes.items():
    print(f"  Duplicate code: {c} (appears {count} times)")

null_codes = [p for p in perms if not p["permission_code"]]
print(f"\nPermissions with NULL/empty permission_code: {len(null_codes)}")
for p in null_codes[:10]:
    print(f"  id={p['id']}, module={p['module']}, page={p['page_name']}, action={p['action']}, name={p['name']}")

# Check role permissions assignment
assigned_pids = set()
for r in roles:
    assigned_pids.update(r["permission_ids"])
    print(f"\nRole: {r['name']} (id={r['id']}, scope={r['scope']}): {r['permissions_count']} permissions assigned")

unassigned_perms = [p for p in perms if p["id"] not in assigned_pids]
print(f"\nTotal unassigned permissions across all roles: {len(unassigned_perms)}")

# Check pages per module
mod_pages = defaultdict(set)
for p in perms:
    mod_pages[p["module"]].add(p.get("page_name") or p.get("screen") or "None")

print("\n--- PAGES / SCREENS MENTIONED IN PERMISSIONS ---")
for mod, pages in sorted(mod_pages.items()):
    print(f"Module '{mod}': {sorted(list(pages))}")
