# AeroDeck website

The official site, https://aerodeck.devbms.com/, generated from this repository's Markdown documents.
Standard library Python only: no Node, no framework, no third-party scripts, fonts or analytics.

```bash
python3 website/build.py            # writes website/dist (noindex: not for search engines yet)
python3 website/serve.py            # http://127.0.0.1:8790/ with the production headers (deploy/headers.conf)
```

| Path | What it is |
| --- | --- |
| `build.py` | the generator: page list, a small Markdown converter, sidebar and page contents, 404 page, robots.txt |
| `src/index.html` | the home page (`{{HEAD}}`, `{{HEADER}}`, `{{FOOTER}}` are filled in by `build.py`) |
| `src/site.css`, `src/site.js`, `src/theme.js` | styles (dark and light), the theme switch and the annunciator's lamp test |
| `serve.py` | local preview with the same headers as production, including the Content Security Policy |
| `deploy/` | nginx and Docker Compose files, the Cloudflare tunnel unit and `deploy.sh` |

## Rules

- The site loads only its own files. The Content Security Policy forbids inline scripts and styles, so
  write CSS classes, not `style=""`, and add behaviour in `src/site.js`.
- Colours come from the brand (`cockpit/Brand/README.md`). Green, amber and red are status colours, as in
  the app: use them only to say whether something is in place, limited or off.
- Say only what the repository shows. Every number on the home page (tests, recordings, angles, dates)
  points at a test or an entry in the engineering record.
- Until the maintainer approves the public launch the site is built without `--public`: a noindex meta
  tag in every page, a robots.txt that disallows all and an `X-Robots-Tag` header.
- The site links to no private page. The link to the source code appears when the repository is public.

## Deploy

The site runs on the maintainer's server as a read-only nginx container bound to 127.0.0.1, published
by its own Cloudflare tunnel (`aerodeck`). Deploying needs SSH access to that server:

```bash
AERODECK_DEPLOY_HOST=<ssh-host> website/deploy/deploy.sh
```

It builds the site, keeps the previous copy in `site.prev` (the script prints the rollback command),
uploads with `rsync`, reloads nginx, checks `/healthz` and writes the deployed commit to `REVISION`.
