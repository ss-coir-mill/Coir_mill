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

def parse_tree_string(s, depth=0):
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
                'level': depth,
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
            
            children = parse_tree_string(children_str, depth + 1)
            
            # Count descendants
            def count_leaves(node_list):
                c = 0
                for item in node_list:
                    if item['type'] == 'permission':
                        c += 1
                    else:
                        c += count_leaves(item.get('children', []))
                return c
                
            total_caps = count_leaves(children)
            
            items.append({
                'type': 'category',
                'level': depth,
                'key': b_key,
                'title': b_title,
                'total_capabilities': total_caps,
                'children': children
            })
            pos = (close_paren + 1) if close_paren != -1 else cur
            
    return items

tree = parse_tree_string(raw, depth=0)

# Write full rich formatted markdown matching UI representation
md_lines = []

md_lines.append("# Role Permission Tree — Detailed Specification")
md_lines.append("")
md_lines.append("> **Interactive UI Hierarchy**: Exactly matches `Settings & Config -> Role Permission -> Role Permissions Tree`.")
md_lines.append("> **Architecture**: 4-Tier Hierarchy (`Module` -> `Section` -> `Sub Section` -> `Individual Capability`).")
md_lines.append("> **Scope Enforcement**: Granular Multi-Tenant Access Control (`SYSTEM`, `ORGANIZATION`, `COMPANY`).")
md_lines.append("")
md_lines.append("---")
md_lines.append("")
md_lines.append("## Legend")
md_lines.append("")
md_lines.append("| Indicator | Meaning | Description |")
md_lines.append("|---|---|---|")
md_lines.append("| `[ ]` / `[x]` | Permission State | Toggle checkbox for granting capability |")
md_lines.append("| 🟢 `STANDARD` | Low / Standard Risk | Read-only views, lookups, and normal workflow records |")
md_lines.append("| 🟠 `ELEVATED` | Elevated / Financial Risk | Financial disbursements, approvals, wage calculations, invoices |")
md_lines.append("| 🔴 `CRITICAL` | High Risk / Governance | Hard deletion, account deactivation, database resets, security |")
md_lines.append("| 🛡️ `SENSITIVE` | Elevated Audit Shield | Requires explicit privilege delegation and produces immutable WORM logs |")
md_lines.append("| 🌐 `SYSTEM` | SuperAdmin Scope | Available only to platform System Administrators |")
md_lines.append("| 🌐 `ORGANIZATION`| OrgAdmin Scope | Available to Organization Administrators and their companies |")
md_lines.append("| 🌐 `COMPANY` | Company Scope | Standard company tenant operational capability |")
md_lines.append("")
md_lines.append("---")
md_lines.append("")

for mod in tree:
    # Level 0: Module
    total = mod.get('total_capabilities', 0)
    md_lines.append(f"## 📦 Module: {mod['title']} (`{mod['key']}`) — `{total} capabilities`")
    md_lines.append("")
    
    for sec in mod.get('children', []):
        if sec['type'] == 'category':
            # Level 1: Section
            s_total = sec.get('total_capabilities', 0)
            md_lines.append(f"### 📂 Section: {sec['title']} (`{sec['key']}`) — `{s_total} capabilities`")
            md_lines.append("")
            
            for sub in sec.get('children', []):
                if sub['type'] == 'category':
                    # Level 2: Sub-Section
                    sub_total = sub.get('total_capabilities', 0)
                    md_lines.append(f"#### 📁 Subsection: {sub['title']} (`{sub['key']}`) — `{sub_total} capabilities`")
                    md_lines.append("")
                    for leaf in sub.get('children', []):
                        # Level 3: Leaf inside subsection
                        risk_str = ""
                        if leaf['risk_level'] == 'critical':
                            risk_str = " 🔴 `CRITICAL`"
                        elif leaf['risk_level'] in ('financial', 'elevated'):
                            risk_str = " 🟠 `ELEVATED`"
                        elif leaf['risk_level'] == 'standard':
                            risk_str = " 🟢 `STANDARD`"
                        elif leaf['risk_level']:
                            risk_str = f" 🏷️ `{leaf['risk_level'].upper()}`"
                            
                        sens_str = " 🛡️ `SENSITIVE`" if leaf['is_sensitive'] else ""
                        scope_str = f" 🌐 `{leaf['scope'].upper()}`" if leaf.get('scope') else ""
                        pid_str = f" `[ID: {leaf['permission_id']}]`" if leaf.get('permission_id') else ""
                        
                        desc = f"\n      > *{leaf['description']}*" if leaf.get('description') else ""
                        md_lines.append(f"  - [ ] **{leaf['title']}** (`{leaf['permission_code']}`){pid_str}{scope_str}{risk_str}{sens_str}{desc}")
                    md_lines.append("")
                else:
                    # Level 2: Direct Leaf inside Section
                    leaf = sub
                    risk_str = ""
                    if leaf['risk_level'] == 'critical':
                        risk_str = " 🔴 `CRITICAL`"
                    elif leaf['risk_level'] in ('financial', 'elevated'):
                        risk_str = " 🟠 `ELEVATED`"
                    elif leaf['risk_level'] == 'standard':
                        risk_str = " 🟢 `STANDARD`"
                    elif leaf['risk_level']:
                        risk_str = f" 🏷️ `{leaf['risk_level'].upper()}`"
                        
                    sens_str = " 🛡️ `SENSITIVE`" if leaf['is_sensitive'] else ""
                    scope_str = f" 🌐 `{leaf['scope'].upper()}`" if leaf.get('scope') else ""
                    pid_str = f" `[ID: {leaf['permission_id']}]`" if leaf.get('permission_id') else ""
                    
                    desc = f"\n    > *{leaf['description']}*" if leaf.get('description') else ""
                    md_lines.append(f"- [ ] **{leaf['title']}** (`{leaf['permission_code']}`){pid_str}{scope_str}{risk_str}{sens_str}{desc}")
            md_lines.append("")
        else:
            # Direct leaf under module (if any)
            leaf = sec
            risk_str = ""
            if leaf['risk_level'] == 'critical':
                risk_str = " 🔴 `CRITICAL`"
            elif leaf['risk_level'] in ('financial', 'elevated'):
                risk_str = " 🟠 `ELEVATED`"
            elif leaf['risk_level'] == 'standard':
                risk_str = " 🟢 `STANDARD`"
            sens_str = " 🛡️ `SENSITIVE`" if leaf['is_sensitive'] else ""
            scope_str = f" 🌐 `{leaf['scope'].upper()}`" if leaf.get('scope') else ""
            pid_str = f" `[ID: {leaf['permission_id']}]`" if leaf.get('permission_id') else ""
            desc = f"\n  > *{leaf['description']}*" if leaf.get('description') else ""
            md_lines.append(f"- [ ] **{leaf['title']}** (`{leaf['permission_code']}`){pid_str}{scope_str}{risk_str}{sens_str}{desc}")
    md_lines.append("---")
    md_lines.append("")

detailed_content = "\n".join(md_lines)

# Write to c:/ssms/Coir_mill-main/ROLE_PERMISSION_TREE_DETAILED.md
output_path = os.path.join(os.getcwd(), 'ROLE_PERMISSION_TREE_DETAILED.md')
with open(output_path, 'w', encoding='utf-8') as f:
    f.write(detailed_content)

print(f"Exported detailed Markdown tree to: {output_path}")

# Write to brain artifact directory as well
artifact_path = r'C:\Users\sreek\.gemini\antigravity\brain\89cd8a4b-2791-46ce-b6d4-e92b08eff282\SSMS_ROLE_PERMISSION_TREE_DETAILED.md'
with open(artifact_path, 'w', encoding='utf-8') as f:
    f.write(detailed_content)

print(f"Exported detailed Artifact tree to: {artifact_path}")
