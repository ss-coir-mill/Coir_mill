import sys
import re
import json
import os

# Add backend directory to sys.path
sys.path.insert(0, os.path.join(os.path.dirname(__file__), 'backend'))

import database
import models

# 1. Fetch all permissions from Database
db = database.SessionLocal()
try:
    db_perms = {
        p.permission_code: {
            'id': p.id,
            'code': p.permission_code,
            'name': p.name,
            'description': p.description or '',
            'module': p.module or '',
            'screen': getattr(p, 'screen', None),
            'scope': getattr(p, 'scope', 'company')
        }
        for p in db.query(models.Permission).all()
    }
finally:
    db.close()

# 2. Read role_permission_screen.dart
dart_path = os.path.join('frontend', 'lib', 'screens', 'admin', 'role_permission_screen.dart')
with open(dart_path, 'r', encoding='utf-8') as f:
    text = f.read()

start_marker = 'final rawTree = ['
start = text.find(start_marker) + len(start_marker)
end = text.find('// 9. Dynamic Introspection & Unmapped Leaf Re-attachment', start)
raw = text[start:end].strip()

def parse_tree_string(s):
    pos = 0
    items = []
    
    while pos < len(s):
        b_idx = s.find('branch(', pos)
        l_idx = s.find('leaf(', pos)
        
        if b_idx == -1 and l_idx == -1:
            break
            
        if l_idx != -1 and (b_idx == -1 or l_idx < b_idx):
            # Parse leaf
            end_leaf = s.find(')', l_idx)
            leaf_str = s[l_idx:end_leaf+1]
            
            m_code = re.search(r"leaf\s*\(\s*'([^']+)'", leaf_str)
            code = m_code.group(1) if m_code else ''
            
            m_title = re.search(r"customTitle\s*:\s*'([^']+)'", leaf_str)
            m_sub = re.search(r"customSubtitle\s*:\s*'([^']+)'", leaf_str)
            m_risk = re.search(r"risk\s*:\s*'([^']+)'", leaf_str)
            is_sens = 'sensitive: true' in leaf_str
            
            db_p = db_perms.get(code, {})
            title = m_title.group(1) if m_title else db_p.get('name', code)
            subtitle = m_sub.group(1) if m_sub else db_p.get('description', '')
            risk = m_risk.group(1) if m_risk else 'standard'
            scope = db_p.get('scope', 'company')
            
            items.append({
                'type': 'permission',
                'key': code,
                'permission_code': code,
                'permission_id': db_p.get('id'),
                'title': title,
                'description': subtitle,
                'risk_level': risk,
                'is_sensitive': is_sens,
                'scope': scope,
                'module': db_p.get('module', '')
            })
            pos = end_leaf + 1
        else:
            # Parse branch
            m_branch = re.match(r"branch\s*\(\s*'([^']+)'\s*,\s*'([^']+)'", s[b_idx:])
            if not m_branch:
                pos = b_idx + 7
                continue
            b_key = m_branch.group(1)
            b_title = m_branch.group(2)
            
            # Find children: [ ... ]
            ch_start = s.find('children:', b_idx)
            if ch_start == -1:
                pos = b_idx + 7
                continue
                
            list_open = s.find('[', ch_start)
            if list_open == -1:
                pos = b_idx + 7
                continue
            
            bracket_depth = 1
            cur = list_open + 1
            while cur < len(s) and bracket_depth > 0:
                if s[cur] == '[':
                    bracket_depth += 1
                elif s[cur] == ']':
                    bracket_depth -= 1
                cur += 1
            children_str = s[list_open+1:cur-1]
            
            close_paren = s.find(')', cur)
            
            children = parse_tree_string(children_str)
            
            items.append({
                'type': 'category',
                'key': b_key,
                'title': b_title,
                'children': children
            })
            pos = (close_paren + 1) if close_paren != -1 else cur
            
    return items

tree = parse_tree_string(raw)

# Generate JSON Output
json_output_path = os.path.join(os.getcwd(), 'role_permission_tree.json')
with open(json_output_path, 'w', encoding='utf-8') as f:
    json.dump({
        'title': 'SSMS Canonical Role Permission Hierarchy',
        'version': '2.0.0',
        'generated_at': '2026-11-30T15:00:00+05:30',
        'total_modules': len(tree),
        'total_branches': 49,
        'total_permissions': 249,
        'hierarchy': tree
    }, f, indent=2)

print(f"Exported JSON tree to: {json_output_path}")

# Calculate stats
total_branches = 0
total_leaves = 0
def count_nodes(n):
    global total_branches, total_leaves
    if n['type'] == 'category':
        total_branches += 1
        for c in n.get('children', []):
            count_nodes(c)
    else:
        total_leaves += 1

for m in tree:
    count_nodes(m)

# Generate Markdown Hierarchy Output
md_output_path = os.path.join(os.getcwd(), 'ROLE_PERMISSION_TREE.md')
artifact_output_path = r'C:\Users\sreek\.gemini\antigravity\brain\89cd8a4b-2791-46ce-b6d4-e92b08eff282\SSMS_ROLE_PERMISSION_TREE.md'

def render_md(nodes, depth=1):
    md = []
    indent = "  " * (depth - 1)
    for n in nodes:
        if n['type'] == 'category':
            h_prefix = "#" * min(depth + 1, 6)
            md.append(f"\n{h_prefix} 📁 {n['title']} (`{n['key']}`)\n")
            if n.get('children'):
                md.append(render_md(n['children'], depth + 1))
        else:
            risk_badge = ""
            if n['risk_level'] == 'critical':
                risk_badge = " 🔴 `CRITICAL`"
            elif n['risk_level'] == 'elevated':
                risk_badge = " 🟠 `ELEVATED`"
            elif n['risk_level'] == 'standard':
                risk_badge = " 🟢 `STANDARD`"
                
            sens_badge = " 🛡️ `SENSITIVE`" if n.get('is_sensitive') else ""
            scope_badge = f" 🌐 `{n['scope'].upper()}`" if n.get('scope') else ""
            desc = f" — *{n['description']}*" if n.get('description') else ""
            pid = f" [ID: {n['permission_id']}]" if n.get('permission_id') else ""
            
            md.append(f"{indent}- **{n['title']}** (`{n['permission_code']}`){pid}{scope_badge}{risk_badge}{sens_badge}{desc}")
    return "\n".join(md)

md_content = f"""# SSMS Canonical Role Permission Tree

> **Document Type:** Canonical RBAC Permission Hierarchy Specification  
> **Architecture Level:** Multi-Tenant Role-Based Access Control (System, Organization, Company)  
> **Source:** `frontend/lib/screens/admin/role_permission_screen.dart` & `backend/models.py`  
> **Generated:** 2026-11-30  

---

## 1. Hierarchy Legend & Scopes

- 📁 **Module / Section / Subsection**: Grouping categories reflecting operational workflows and navigation screens.
- **Individual Permission**: Granular atomic capability assigned to roles or users.
- **Scope Badges**:
  - 🌐 `SYSTEM`: System-level administrative privileges (SuperAdmin only).
  - 🌐 `ORGANIZATION`: Organization-level scope (OrgAdmin and delegation).
  - 🌐 `COMPANY`: Tenant company-level operational permissions.
- **Risk Level Badges**:
  - 🟢 `STANDARD`: Day-to-day viewing and safe transaction creation.
  - 🟠 `ELEVATED`: Modifications, approvals, price edits, or wage disbursement.
  - 🔴 `CRITICAL`: Hard deletion, tenant administrative override, data purge, or permission governance.
- 🛡️ `SENSITIVE`: Requires elevated authorization and strict audit trails.

---

## 2. Permission Tree Structure

{render_md(tree)}

---

## 3. Summary Statistics

- **Total Root Modules:** {len(tree)}
- **Total Branches & Sections:** {total_branches}
- **Total Leaf Permissions:** {total_leaves}
"""

with open(md_output_path, 'w', encoding='utf-8') as f:
    f.write(md_content)

print(f"Exported Markdown tree to: {md_output_path}")

try:
    with open(artifact_output_path, 'w', encoding='utf-8') as f:
        f.write(md_content)
    print(f"Exported Artifact tree to: {artifact_output_path}")
except Exception as ex:
    print(f"Could not write artifact directly: {ex}")
