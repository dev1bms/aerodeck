#!/usr/bin/env python3
"""Build the AeroDeck website (https://aerodeck.devbms.com/) into website/dist/. Standard library only.

    python3 website/build.py [--public]

The home page is website/src/index.html; the documentation pages are rendered from the repository's own Markdown
(the list PAGES below), so the site and the repository never disagree. Without --public every page carries
noindex and robots.txt disallows everything (Developer Preview, before the public release).
Links to repository files that are not published on the site are shown as plain paths.
"""
import html, os, re, shutil, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
SRC = os.path.join(HERE, "src")
OUT = os.path.join(HERE, "dist")
PUBLIC = "--public" in sys.argv
# Linked only in the public build: until the repository is public the site names files without linking them.
REPO_URL = "https://github.com/dev1bms/aerodeck"


def repo_link(rel):
    """GitHub address of a repository file or folder (public build only), or None."""
    rel = os.path.normpath(rel)
    if not PUBLIC or rel.startswith("..") or not os.path.exists(os.path.join(ROOT, rel)): return None
    return "%s/%s/main/%s" % (REPO_URL, "tree" if os.path.isdir(os.path.join(ROOT, rel)) else "blob", rel)

# (repository file, site path, title, nav group)
PAGES = [
    ("docs/GETTING_STARTED.md", "docs/getting-started", "Getting started", "Start here"),
    ("docs/ARCHITECTURE.md", "docs/architecture", "Architecture", "Start here"),
    ("docs/SAFETY_DESIGN.md", "docs/safety-design", "Safety design", "Start here"),
    ("docs/DEVELOPER_PREVIEW.md", "docs/developer-preview", "Developer Preview", "Start here"),
    ("docs/ROADMAP.md", "docs/roadmap", "Roadmap", "Start here"),
    ("cockpit/README.md", "docs/cockpit", "AeroDeck Cockpit", "Components"),
    ("core/README.md", "docs/core", "AeroDeck Core", "Components"),
    ("bridge/README.md", "docs/bridge", "AeroDeck Bridge", "Components"),
    ("hardware/README.md", "docs/hardware", "AeroDeck Hardware", "Components"),
    ("lab/README.md", "docs/lab", "AeroDeck Lab", "Components"),
    ("analytics/README.md", "docs/analytics", "AeroDeck Analytics", "Components"),
    ("doctor/README.md", "docs/doctor", "AeroDeck Doctor", "Components"),
    ("builder/README.md", "docs/builder", "AeroDeck Builder", "Components"),
    ("academy/README.md", "docs/academy", "AeroDeck Academy", "Components"),
    ("lab/sitl/README.md", "docs/sitl", "Simulator (SITL)", "Lab and Academy"),
    ("academy/01_why_it_drifts.md", "docs/academy/why-it-drifts", "Lesson 1: why it drifts", "Lab and Academy"),
    ("academy/02_mavlink_in_one_evening.md", "docs/academy/mavlink-in-one-evening", "Lesson 2: MAVLink in one evening", "Lab and Academy"),
    ("academy/03_modes_and_failsafes.md", "docs/academy/modes-and-failsafes", "Lesson 3: modes and failsafes", "Lab and Academy"),
    ("academy/04_heights_indoors.md", "docs/academy/heights-indoors", "Lesson 4: heights indoors", "Lab and Academy"),
    ("docs/studies/MAVLINK_SIGNING.md", "docs/studies/mavlink-signing", "Study: MAVLink 2 signing", "Lab and Academy"),
    ("SAFETY.md", "docs/safety", "Safety notice", "Project"),
    ("CONTRIBUTING.md", "docs/contributing", "Contributing", "Project"),
    ("docs/FIRST_CONTRIBUTION.md", "docs/first-contribution", "Your first contribution", "Project"),
    ("GOVERNANCE.md", "docs/governance", "Governance", "Project"),
    ("SECURITY.md", "docs/security", "Security policy", "Project"),
    ("CODE_OF_CONDUCT.md", "docs/code-of-conduct", "Code of conduct", "Project"),
    ("LICENSING.md", "docs/licensing", "Licensing", "Project"),
    ("CHANGELOG.md", "docs/changelog", "Changelog", "Project"),
]
BY_FILE = {os.path.normpath(f): p for f, p, _, _ in PAGES}
BY_FILE["docs/README.md"] = "docs/getting-started"


# ---------------------------------------------------------------- Markdown (the subset the project's docs use)

def slug(text):
    s = re.sub(r"<[^>]+>", "", text).lower()
    return re.sub(r"[^a-z0-9]+", "-", s).strip("-") or "section"


def resolve(href, src_file, depth):
    """A link in src_file: a site page, an anchor, an outside URL, or None (not on the site)."""
    if re.match(r"^(https?:|mailto:)", href): return href
    if href.startswith("#"): return href
    path, _, frag = href.partition("#")
    target = os.path.normpath(os.path.join(os.path.dirname(src_file), path))
    if target in BY_FILE or target.rstrip("/") + "/README.md" in BY_FILE:
        page = BY_FILE.get(target) or BY_FILE[target.rstrip("/") + "/README.md"]
        return "../" * depth + page + "/" + ("#" + frag if frag else "")
    return None


def inline(text, src_file, depth):
    codes = []
    def keep(m):
        codes.append(m.group(2)); return "\x00%d\x00" % (len(codes) - 1)
    t = re.sub(r"(`+)(.+?)\1", keep, text)
    t = html.escape(t, quote=False)
    def img(m):
        return '<span class="muted">[image: %s]</span>' % m.group(1)
    t = re.sub(r"!\[([^\]]*)\]\(([^)\s]+)\)", img, t)
    def link(m):
        label, href = m.group(1), html.unescape(m.group(2))
        url = resolve(href, src_file, depth)
        if url is None and not href.startswith(("http", "#", "mailto:")):
            url = repo_link(os.path.join(os.path.dirname(src_file), href.partition("#")[0]))
        if url is None: return '<span class="repo-path" title="in the repository">%s</span>' % label
        ext = ' rel="noopener"' if url.startswith("http") else ""
        return '<a href="%s"%s>%s</a>' % (html.escape(url), ext, label)
    t = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", link, t)
    t = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", t)
    t = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<em>\1</em>", t)
    t = re.sub(r"(?<![\w>\"/=])(https?://[^\s<)]+[^\s<).,;])", r'<a href="\1" rel="noopener">\1</a>', t)
    return re.sub(r"\x00(\d+)\x00", lambda m: "<code>%s</code>" % html.escape(codes[int(m.group(1))], quote=False), t)


def cells(line):
    out, cur, code, i = [], "", False, 0
    s = line.strip().strip("|") if not line.strip().endswith("\\|") else line.strip()[1:]
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s) and s[i + 1] == "|": cur += "|"; i += 2; continue
        if c == "`": code = not code
        if c == "|" and not code: out.append(cur.strip()); cur = ""
        else: cur += c
        i += 1
    out.append(cur.strip())
    return out


def render(md, src_file, depth):
    lines = md.split("\n")
    out, i, toc = [], 0, []
    para = []
    def flush():
        if para: out.append("<p>%s</p>" % inline(" ".join(para), src_file, depth)); para.clear()
    while i < len(lines):
        ln = lines[i]
        if ln.startswith("```"):
            flush(); lang = ln[3:].strip(); body = []; i += 1
            while i < len(lines) and not lines[i].startswith("```"): body.append(lines[i]); i += 1
            out.append('<pre class="code"%s><code>%s</code></pre>' % (' data-lang="%s"' % html.escape(lang) if lang else "",
                                                                        html.escape("\n".join(body), quote=False)))
            i += 1; continue
        m = re.match(r"^(#{1,6})\s+(.*)$", ln)
        if m:
            flush(); n = len(m.group(1)); txt = inline(m.group(2), src_file, depth); hid = slug(m.group(2))
            if n == 1: out.append("<h1>%s</h1>" % txt)
            else:
                out.append('<h%d id="%s">%s</h%d>' % (n, hid, txt, n))
                if n == 2: toc.append((hid, re.sub(r"<[^>]+>", "", txt)))
            i += 1; continue
        if ln.startswith("|") and i + 1 < len(lines) and re.match(r"^\|[\s:|-]+\|?\s*$", lines[i + 1]):
            flush(); head = cells(ln); i += 2; rows = []
            while i < len(lines) and lines[i].startswith("|"): rows.append(cells(lines[i])); i += 1
            t = ['<div class="table"><table><thead><tr>%s</tr></thead><tbody>' % "".join("<th>%s</th>" % inline(c, src_file, depth) for c in head)]
            for r in rows: t.append("<tr>%s</tr>" % "".join("<td>%s</td>" % inline(c, src_file, depth) for c in r))
            out.append("".join(t) + "</tbody></table></div>"); continue
        if ln.startswith(">"):
            flush(); body = []
            while i < len(lines) and lines[i].startswith(">"): body.append(lines[i][1:].lstrip()); i += 1
            out.append('<blockquote>%s</blockquote>' % render("\n".join(body), src_file, depth)[0]); continue
        if re.match(r"^\s*([-*]|\d+\.)\s+", ln):
            flush(); block = []
            while i < len(lines) and (re.match(r"^\s*([-*]|\d+\.)\s+", lines[i]) or (lines[i].startswith("  ") and lines[i].strip())):
                block.append(lines[i]); i += 1
            out.append(listify(block, src_file, depth)); continue
        if re.match(r"^\s*---+\s*$", ln): flush(); out.append("<hr>"); i += 1; continue
        if ln.lstrip().startswith("<"): flush(); i += 1; continue          # raw HTML (README banners): not rendered
        if not ln.strip(): flush(); i += 1; continue
        para.append(ln.strip()); i += 1
    flush()
    return "\n".join(out), toc


def listify(block, src_file, depth):
    items = []                      # (indent, ordered, text)
    for ln in block:
        m = re.match(r"^(\s*)([-*]|\d+\.)\s+(.*)$", ln)
        if m: items.append([len(m.group(1)), m.group(2)[-1] == ".", m.group(3)])
        elif items: items[-1][2] += " " + ln.strip()
    def build(k, indent):
        tag = "ol" if items[k][1] else "ul"; parts = []
        while k < len(items) and items[k][0] >= indent:
            if items[k][0] > indent:
                sub, k = build(k, items[k][0]); parts[-1] = parts[-1][:-5] + sub + "</li>"; continue
            parts.append("<li>%s</li>" % inline(items[k][2], src_file, depth)); k += 1
        return "<%s>%s</%s>" % (tag, "".join(parts), tag), k
    html_out, _ = build(0, items[0][0])
    return html_out


# ---------------------------------------------------------------- pages

def head(title, depth, description):
    p = "../" * depth
    robots = "" if PUBLIC else '<meta name="robots" content="noindex, nofollow">\n'
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)}</title>
<meta name="description" content="{html.escape(description)}">
{robots}<meta name="color-scheme" content="dark light">
<meta name="theme-color" content="#0C1422" media="(prefers-color-scheme: dark)">
<meta name="theme-color" content="#F2F5F8" media="(prefers-color-scheme: light)">
<link rel="icon" href="{p}assets/aerodeck-tile.svg" type="image/svg+xml">
<link rel="preload" href="{p}assets/IBMPlexSans-SemiBold.ttf" as="font" type="font/ttf" crossorigin>
<link rel="stylesheet" href="{p}assets/site.css">
<script src="{p}assets/theme.js"></script>
</head>"""


def source_link():
    if PUBLIC: return '<a class="source" href="%s" rel="noopener">Source on GitHub</a>' % REPO_URL
    return '<span class="source" title="The repository opens with the Developer Preview, after the maintainer\'s final review">Source · opening soon</span>'


def header(depth, current):
    p = "../" * depth
    def nav(href, label, key):
        cur = ' aria-current="page"' if key == current else ""
        return f'<a href="{p}{href}"{cur}>{label}</a>'
    return f"""<a class="skip" href="#main">Skip to content</a>
<header class="bar">
  <a class="brand" href="{p}" aria-label="AeroDeck home"><img src="{p}assets/aerodeck-mark-transparent.svg" alt="" width="34" height="27"><span>AeroDeck</span></a>
  <nav class="links" aria-label="Main">
    {nav("docs/getting-started/", "Docs", "docs")}
    {nav("#components", "Components", "components")}
    {nav("docs/safety-design/", "Safety", "safety")}
    {nav("docs/roadmap/", "Roadmap", "roadmap")}
    {source_link()}
  </nav>
  <button class="theme" type="button" aria-label="Switch between dark and light" data-theme-toggle><svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><circle cx="12" cy="12" r="8.5" fill="none" stroke="currentColor" stroke-width="1.6"/><path d="M12 3.5a8.5 8.5 0 0 1 0 17z" fill="currentColor"/></svg></button>
</header>"""


def footer(depth):
    p = "../" * depth
    return f"""<footer class="foot">
  <div class="foot-brand"><img src="{p}assets/aerodeck-mark-transparent.svg" alt="" width="28" height="22"><div><strong>AeroDeck</strong><span>Intelligent flight control</span></div></div>
  <p>&copy; 2026 Belal Alswerki, Founder &amp; Lead Maintainer. Developer Preview: experimental software for experimental aircraft. Fly only where the law allows. AeroDeck is not affiliated with ArduPilot or DroneBridge. Software <a href="https://www.apache.org/licenses/LICENSE-2.0">Apache-2.0</a>, hardware <a href="https://ohwr.org/cern_ohl_p_v2.txt">CERN-OHL-P-2.0</a>, documentation and this site&rsquo;s text <a href="https://creativecommons.org/licenses/by/4.0/">CC BY 4.0</a>.</p>
  <nav aria-label="Project"><a href="{p}docs/safety/">Safety notice</a><a href="{p}docs/security/">Security</a><a href="{p}docs/contributing/">Contributing</a><a href="{p}docs/licensing/">Licensing</a></nav>
</footer>
<script src="{p}assets/site.js" defer></script>
</body>
</html>
"""


def crumb_source(src):
    url = repo_link(src)
    if url: return '<a class="repo-path" href="%s" rel="noopener">%s</a>' % (html.escape(url), html.escape(src))
    return '<span class="repo-path">%s</span>' % html.escape(src)


def doc_page(src, path, title, group):
    depth = path.count("/") + 1
    body, toc = render(open(os.path.join(ROOT, src), encoding="utf-8").read(), src, depth)
    p = "../" * depth
    groups = {}
    for f, pth, t, g in PAGES: groups.setdefault(g, []).append((pth, t))
    side = []
    for g, items in groups.items():
        side.append('<p class="side-h">%s</p><ul>' % g)
        for pth, t in items:
            cur = ' aria-current="page"' if pth == path else ""
            side.append('<li><a href="%s%s/"%s>%s</a></li>' % (p, pth, cur, html.escape(t)))
        side.append("</ul>")
    toc_html = ""
    if len(toc) > 2:
        toc_html = '<nav class="toc" aria-label="On this page"><p class="side-h">On this page</p><ul>%s</ul></nav>' % "".join(
            '<li><a href="#%s">%s</a></li>' % (h, html.escape(t)) for h, t in toc)
    current = "safety" if path == "docs/safety-design" else ("roadmap" if path == "docs/roadmap" else "docs")
    return (head("%s · AeroDeck" % title, depth, "AeroDeck documentation: %s." % title) + "\n<body class=\"doc\">\n" + header(depth, current)
            + f"""
<div class="doc-wrap">
  <details class="side-mobile"><summary>Documentation</summary><nav aria-label="Documentation">{"".join(side)}</nav></details>
  <aside class="side"><nav aria-label="Documentation">{"".join(side)}</nav></aside>
  <main id="main" class="prose">
    <p class="crumb"><span>Docs</span> / {html.escape(group)} · {crumb_source(src)}</p>
{body}
  </main>
  {toc_html}
</div>
""" + footer(depth))


def main():
    if os.path.exists(OUT): shutil.rmtree(OUT)
    os.makedirs(os.path.join(OUT, "assets"))
    for f in ("site.css", "site.js", "theme.js"):
        shutil.copy2(os.path.join(SRC, f), os.path.join(OUT, "assets", f))
    brand = os.path.join(ROOT, "cockpit", "Brand")
    for f in ("svg/aerodeck-mark-transparent.svg", "svg/aerodeck-tile.svg", "svg/aerodeck-mark-official.svg"):
        shutil.copy2(os.path.join(brand, f), os.path.join(OUT, "assets", os.path.basename(f)))
    shutil.copy2(os.path.join(brand, "fonts", "IBMPlexSans-SemiBold.ttf"), os.path.join(OUT, "assets"))
    shutil.copy2(os.path.join(brand, "fonts", "IBM-Plex-LICENSE.txt"), os.path.join(OUT, "assets"))
    index = open(os.path.join(SRC, "index.html"), encoding="utf-8").read()
    index = index.replace("{{HEAD}}", head("AeroDeck · Intelligent flight control", 0,
        "AeroDeck: an open drone ground station for macOS and iOS, built safety first. Developer Preview."))
    index = index.replace("{{HEADER}}", header(0, "home")).replace("{{FOOTER}}", footer(0))
    if PUBLIC:
        index = index.replace("{{EYEBROW}}", "Developer Preview · open source").replace("{{SOURCE_NOTE}}",
            'The source is on GitHub: <a href="%s" rel="noopener">dev1bms/aerodeck</a>. The full guide: '
            '<a href="docs/getting-started/">getting started</a>.' % REPO_URL)
    else:
        index = index.replace("{{EYEBROW}}", "Developer Preview · open source after review").replace("{{SOURCE_NOTE}}",
            "The repository opens with the Developer Preview, after the maintainer&rsquo;s final review. Until then the "
            'full guide is here: <a href="docs/getting-started/">getting started</a>.')
    open(os.path.join(OUT, "index.html"), "w", encoding="utf-8").write(index)
    for src, path, title, group in PAGES:
        os.makedirs(os.path.join(OUT, path), exist_ok=True)
        open(os.path.join(OUT, path, "index.html"), "w", encoding="utf-8").write(doc_page(src, path, title, group))
    nf = (head("Not found · AeroDeck", 0, "Page not found.").replace('href="assets/', 'href="/assets/').replace('src="assets/', 'src="/assets/')
          + "\n<body>\n" + header(0, "").replace('href="docs/', 'href="/docs/').replace('href="#', 'href="/#').replace('src="assets/', 'src="/assets/').replace('href=""', 'href="/"')
          + '\n<main id="main" class="notfound"><p class="eyebrow">404 · No such page</p><h1>This page is not on the map.</h1>'
          + '<p>Go to the <a href="/">home page</a> or the <a href="/docs/getting-started/">getting-started guide</a>.</p></main>\n'
          + footer(0).replace('href="docs/', 'href="/docs/').replace('src="assets/', 'src="/assets/'))
    open(os.path.join(OUT, "404.html"), "w", encoding="utf-8").write(nf)
    robots = "User-agent: *\nAllow: /\n" if PUBLIC else "User-agent: *\nDisallow: /\n"
    open(os.path.join(OUT, "robots.txt"), "w").write(robots)
    n = sum(len(fs) for _, _, fs in os.walk(OUT))
    print("website: %d files in %s (%s)" % (n, os.path.relpath(OUT, ROOT), "public" if PUBLIC else "noindex"))


if __name__ == "__main__":
    main()
