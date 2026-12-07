import json
import os

with open('role_permission_tree.json', 'r', encoding='utf-8') as f:
    data = json.load(f)

tree_json_str = json.dumps(data['hierarchy'])

html_template = f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>SSMS Role Permission Tree — Interactive Reference</title>
  <style>
    :root {{
      --primary: #1976d2;
      --primary-light: #e3f2fd;
      --bg: #f8fafc;
      --card-bg: #ffffff;
      --text: #1e293b;
      --text-muted: #64748b;
      --border: #e2e8f0;
      --badge-standard: #10b981;
      --badge-elevated: #f59e0b;
      --badge-critical: #ef4444;
      --badge-sensitive: #8b5cf6;
      --badge-scope: #3b82f6;
    }}
    * {{
      box-sizing: border-box;
      margin: 0;
      padding: 0;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
    }}
    body {{
      background: var(--bg);
      color: var(--text);
      padding: 24px;
      line-height: 1.5;
    }}
    .container {{
      max-width: 1200px;
      margin: 0 auto;
    }}
    header {{
      background: var(--card-bg);
      padding: 24px;
      border-radius: 12px;
      border: 1px solid var(--border);
      box-shadow: 0 1px 3px rgba(0,0,0,0.05);
      margin-bottom: 20px;
    }}
    h1 {{
      font-size: 24px;
      font-weight: 700;
      color: #0f172a;
      display: flex;
      align-items: center;
      gap: 10px;
    }}
    .subtitle {{
      color: var(--text-muted);
      font-size: 14px;
      margin-top: 6px;
    }}
    .stats-bar {{
      display: flex;
      gap: 20px;
      margin-top: 16px;
      padding-top: 16px;
      border-top: 1px solid var(--border);
      flex-wrap: wrap;
    }}
    .stat-pill {{
      background: var(--primary-light);
      color: var(--primary);
      padding: 6px 14px;
      border-radius: 20px;
      font-size: 13px;
      font-weight: 600;
      display: inline-flex;
      align-items: center;
      gap: 6px;
    }}
    .controls {{
      background: var(--card-bg);
      padding: 16px 20px;
      border-radius: 10px;
      border: 1px solid var(--border);
      display: flex;
      gap: 16px;
      align-items: center;
      flex-wrap: wrap;
      margin-bottom: 20px;
    }}
    .search-box {{
      flex: 1;
      min-width: 250px;
      position: relative;
    }}
    .search-box input {{
      width: 100%;
      padding: 10px 14px;
      border-radius: 8px;
      border: 1px solid var(--border);
      font-size: 14px;
      outline: none;
      transition: border 0.2s;
    }}
    .search-box input:focus {{
      border-color: var(--primary);
    }}
    .filter-group {{
      display: flex;
      gap: 6px;
      align-items: center;
    }}
    .filter-btn {{
      background: #f1f5f9;
      border: 1px solid var(--border);
      padding: 6px 12px;
      border-radius: 6px;
      font-size: 13px;
      cursor: pointer;
      font-weight: 500;
      color: var(--text-muted);
      transition: all 0.2s;
    }}
    .filter-btn.active {{
      background: var(--primary);
      color: #fff;
      border-color: var(--primary);
    }}
    .btn-action {{
      background: #ffffff;
      border: 1px solid var(--border);
      padding: 6px 14px;
      border-radius: 6px;
      font-size: 13px;
      font-weight: 600;
      cursor: pointer;
      color: #334155;
    }}
    .btn-action:hover {{
      background: #f8fafc;
    }}
    /* Tree Card Styles */
    .module-card {{
      background: var(--card-bg);
      border-radius: 10px;
      border: 1px solid var(--border);
      margin-bottom: 16px;
      overflow: hidden;
      box-shadow: 0 1px 2px rgba(0,0,0,0.03);
    }}
    .module-header {{
      padding: 14px 18px;
      background: #f8fafc;
      border-bottom: 1px solid var(--border);
      display: flex;
      align-items: center;
      justify-content: space-between;
      cursor: pointer;
      user-select: none;
    }}
    .module-title-area {{
      display: flex;
      align-items: center;
      gap: 12px;
    }}
    .chevron {{
      font-size: 14px;
      color: var(--text-muted);
      transition: transform 0.2s;
    }}
    .chevron.collapsed {{
      transform: rotate(-90deg);
    }}
    .module-title {{
      font-size: 16px;
      font-weight: 700;
      color: #0f172a;
    }}
    .module-code {{
      font-size: 12px;
      color: var(--text-muted);
      font-family: monospace;
      background: #e2e8f0;
      padding: 2px 6px;
      border-radius: 4px;
    }}
    .module-count {{
      font-size: 12px;
      color: var(--text-muted);
    }}
    .module-content {{
      padding: 16px 20px;
    }}
    .module-content.collapsed {{
      display: none;
    }}
    /* Section */
    .section-block {{
      background: #fafafa;
      border-radius: 8px;
      border: 1px solid #eef2f6;
      margin-bottom: 14px;
      overflow: hidden;
    }}
    .section-header {{
      padding: 10px 14px;
      background: #f1f5f9;
      display: flex;
      align-items: center;
      justify-content: space-between;
      cursor: pointer;
      user-select: none;
    }}
    .section-title {{
      font-size: 14px;
      font-weight: 600;
      color: #1e293b;
      display: flex;
      align-items: center;
      gap: 8px;
    }}
    .section-content {{
      padding: 12px 14px;
    }}
    .section-content.collapsed {{
      display: none;
    }}
    /* SubSection */
    .sub-section-block {{
      background: #ffffff;
      border-radius: 6px;
      border: 1px solid #e2e8f0;
      margin-bottom: 10px;
      padding: 10px 12px;
    }}
    .sub-section-title {{
      font-size: 13px;
      font-weight: 600;
      color: #475569;
      margin-bottom: 8px;
      display: flex;
      align-items: center;
      gap: 6px;
    }}
    /* Leaf Item */
    .leaf-item {{
      display: flex;
      align-items: flex-start;
      gap: 12px;
      padding: 8px 10px;
      border-radius: 6px;
      transition: background 0.15s;
      border-bottom: 1px solid #f1f5f9;
    }}
    .leaf-item:last-child {{
      border-bottom: none;
    }}
    .leaf-item:hover {{
      background: #f8fafc;
    }}
    .leaf-checkbox {{
      margin-top: 3px;
      width: 16px;
      height: 16px;
      accent-color: var(--primary);
      cursor: pointer;
    }}
    .leaf-info {{
      flex: 1;
    }}
    .leaf-header {{
      display: flex;
      align-items: center;
      gap: 8px;
      flex-wrap: wrap;
    }}
    .leaf-title {{
      font-size: 13px;
      font-weight: 600;
      color: #1e293b;
    }}
    .leaf-code {{
      font-size: 11px;
      font-family: monospace;
      color: #64748b;
      background: #f1f5f9;
      padding: 1px 5px;
      border-radius: 4px;
    }}
    .leaf-id {{
      font-size: 11px;
      color: #94a3b8;
    }}
    .badge {{
      font-size: 10px;
      font-weight: 700;
      text-transform: uppercase;
      padding: 2px 6px;
      border-radius: 4px;
      letter-spacing: 0.5px;
    }}
    .badge-scope {{
      background: #dbeafe;
      color: #1d4ed8;
    }}
    .badge-standard {{
      background: #d1fae5;
      color: #047857;
    }}
    .badge-elevated {{
      background: #fef3c7;
      color: #b45309;
    }}
    .badge-critical {{
      background: #fee2e2;
      color: #b91c1c;
    }}
    .badge-sensitive {{
      background: #ede9fe;
      color: #6d28d9;
    }}
    .leaf-desc {{
      font-size: 12px;
      color: #64748b;
      margin-top: 2px;
    }}
  </style>
</head>
<body>
  <div class="container">
    <header>
      <h1>🛡️ SSMS Role Permission Tree — Complete Hierarchy</h1>
      <div class="subtitle">Complete visual hierarchy mirroring <code>Settings & Config -> Role Permission -> Role Permissions Tree</code></div>
      <div class="stats-bar">
        <span class="stat-pill">📦 6 Root Modules</span>
        <span class="stat-pill">📂 49 Branches & Sections</span>
        <span class="stat-pill">🔑 249 Leaf Permissions</span>
        <span class="stat-pill">🌐 Multi-Tenant Scoping (System / Org / Company)</span>
      </div>
    </header>

    <div class="controls">
      <div class="search-box">
        <input type="text" id="searchInput" placeholder="Search permissions, modules, or codes (e.g. products, salary, delete)..." oninput="applyFilters()">
      </div>
      <div class="filter-group">
        <span style="font-size: 13px; color: var(--text-muted); font-weight: 500;">Scope:</span>
        <button class="filter-btn active" onclick="setScopeFilter('all', this)">All</button>
        <button class="filter-btn" onclick="setScopeFilter('company', this)">Company</button>
        <button class="filter-btn" onclick="setScopeFilter('organization', this)">Organization</button>
        <button class="filter-btn" onclick="setScopeFilter('system', this)">System</button>
      </div>
      <div class="filter-group">
        <button class="btn-action" onclick="toggleAll(true)">Expand All</button>
        <button class="btn-action" onclick="toggleAll(false)">Collapse All</button>
      </div>
    </div>

    <div id="treeContainer"></div>
  </div>

  <script>
    const treeData = {tree_json_str};
    let currentScope = 'all';

    function setScopeFilter(scope, btn) {{
      currentScope = scope;
      document.querySelectorAll('.filter-group:nth-child(2) .filter-btn').forEach(b => b.classList.remove('active'));
      btn.classList.add('active');
      applyFilters();
    }}

    function renderTree(filterText = '', scopeFilter = 'all') {{
      const container = document.getElementById('treeContainer');
      container.innerHTML = '';
      const query = filterText.toLowerCase().trim();

      treeData.forEach((mod, modIdx) => {{
        const modCard = document.createElement('div');
        modCard.className = 'module-card';

        // Filter module
        const modChildrenHtml = [];
        let modMatches = 0;

        (mod.children || []).forEach((sec, secIdx) => {{
          const secChildrenHtml = [];
          let secMatches = 0;

          (sec.children || []).forEach((item) => {{
            if (item.type === 'category') {{
              // SubSection
              const leafHtmls = [];
              let subMatches = 0;
              (item.children || []).forEach(leaf => {{
                if (matchesFilter(leaf, query, scopeFilter)) {{
                  leafHtmls.push(renderLeaf(leaf));
                  subMatches++;
                }}
              }});
              if (subMatches > 0) {{
                secChildrenHtml.push(`
                  <div class="sub-section-block">
                    <div class="sub-section-title">📁 ${{item.title}} <span class="module-count">(${{subMatches}} items)</span></div>
                    ${{leafHtmls.join('')}}
                  </div>
                `);
                secMatches += subMatches;
              }}
            }} else {{
              // Direct Leaf
              if (matchesFilter(item, query, scopeFilter)) {{
                secChildrenHtml.push(renderLeaf(item));
                secMatches++;
              }}
            }}
          }});

          if (secMatches > 0) {{
            modChildrenHtml.push(`
              <div class="section-block">
                <div class="section-header" onclick="toggleCollapse(this.nextElementSibling, this.querySelector('.chevron'))">
                  <div class="section-title">
                    <span class="chevron">▼</span>
                    📂 ${{sec.title}}
                    <span class="module-code">${{sec.key}}</span>
                  </div>
                  <span class="module-count">${{secMatches}} capabilities</span>
                </div>
                <div class="section-content">
                  ${{secChildrenHtml.join('')}}
                </div>
              </div>
            `);
            modMatches += secMatches;
          }}
        }});

        if (modMatches > 0) {{
          modCard.innerHTML = `
            <div class="module-header" onclick="toggleCollapse(this.nextElementSibling, this.querySelector('.chevron'))">
              <div class="module-title-area">
                <span class="chevron">▼</span>
                <span class="module-title">📦 ${{mod.title}}</span>
                <span class="module-code">${{mod.key}}</span>
              </div>
              <span class="module-count">${{modMatches}} capabilities</span>
            </div>
            <div class="module-content">
              ${{modChildrenHtml.join('')}}
            </div>
          `;
          container.appendChild(modCard);
        }}
      }});

      if (container.children.length === 0) {{
        container.innerHTML = '<div style="text-align:center; padding:40px; color:#64748b;">No permissions found matching your search and filter criteria.</div>';
      }}
    }}

    function matchesFilter(leaf, query, scopeFilter) {{
      if (scopeFilter !== 'all') {{
        const s = (leaf.scope || 'company').toLowerCase();
        if (s !== scopeFilter) return false;
      }}
      if (!query) return true;
      const t = (leaf.title || '').toLowerCase();
      const c = (leaf.permission_code || '').toLowerCase();
      const d = (leaf.description || '').toLowerCase();
      return t.includes(query) || c.includes(query) || d.includes(query);
    }}

    function renderLeaf(leaf) {{
      let riskBadge = '';
      if (leaf.risk_level === 'critical') {{
        riskBadge = '<span class="badge badge-critical">Critical</span>';
      }} else if (leaf.risk_level === 'financial' || leaf.risk_level === 'elevated') {{
        riskBadge = '<span class="badge badge-elevated">Elevated</span>';
      }} else if (leaf.risk_level === 'standard') {{
        riskBadge = '<span class="badge badge-standard">Standard</span>';
      }}

      const sensBadge = leaf.is_sensitive ? '<span class="badge badge-sensitive">🛡️ Sensitive</span>' : '';
      const scopeBadge = leaf.scope ? `<span class="badge badge-scope">${{leaf.scope.toUpperCase()}}</span>` : '';
      const pidStr = leaf.permission_id ? `<span class="leaf-id">ID: ${{leaf.permission_id}}</span>` : '';

      return `
        <div class="leaf-item">
          <input type="checkbox" class="leaf-checkbox" checked title="Enabled">
          <div class="leaf-info">
            <div class="leaf-header">
              <span class="leaf-title">${{leaf.title}}</span>
              <span class="leaf-code">${{leaf.permission_code}}</span>
              ${{pidStr}}
              ${{scopeBadge}}
              ${{riskBadge}}
              ${{sensBadge}}
            </div>
            ${{leaf.description ? `<div class="leaf-desc">${{leaf.description}}</div>` : ''}}
          </div>
        </div>
      `;
    }}

    function toggleCollapse(contentElem, chevronElem) {{
      contentElem.classList.toggle('collapsed');
      if (chevronElem) {{
        chevronElem.classList.toggle('collapsed');
      }}
    }}

    function toggleAll(expand) {{
      document.querySelectorAll('.module-content, .section-content').forEach(el => {{
        if (expand) el.classList.remove('collapsed');
        else el.classList.add('collapsed');
      }});
      document.querySelectorAll('.chevron').forEach(el => {{
        if (expand) el.classList.remove('collapsed');
        else el.classList.add('collapsed');
      }});
    }}

    function applyFilters() {{
      const query = document.getElementById('searchInput').value;
      renderTree(query, currentScope);
    }}

    // Initial render
    renderTree();
  </script>
</body>
</html>
"""

html_path = os.path.join(os.getcwd(), 'role_permission_tree.html')
with open(html_path, 'w', encoding='utf-8') as f:
    f.write(html_template)

print(f"Exported interactive HTML tree to: {html_path}")
