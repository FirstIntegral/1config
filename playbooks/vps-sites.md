# Websites on a VPS

Read when: you create, configure, or deploy a website that a VPS serves, in any project folder.

This file is text. `setup.sh` installs nothing for it, and no 1config script connects to a server. It applies only when a task reaches a server the user owns.

## The server's facts are private

The server's address, SSH alias, port, user, paths, the other sites on it, and every exception the user grants to a rule below are that user's facts. They stay out of 1config and out of every file a public repository tracks.

- One project: its `AGENTS.md` (`## Host`, `## Deploy`) where git does not track that file. Otherwise a gitignored file of the project, named in `notes.allow` so it rides machine-notes.
- Every project on this machine: key `vps` in gitignored `~/.agents/local.json`, for example `{"vps": {"ssh": "<alias>", "web_server": "nginx", "exceptions": []}}`. No script reads that key.

An exception written there wins over this file for that site. Write a new fact there in the turn you learn it.

## What needs a yes

A site or a deploy the user asked for covers that site's files, that site's config, the lines that register the site with the server, and the Cloudflare defaults below. Each of these waits for a yes that names it: a change to another site, to the firewall, to a package, to any other DNS or CDN setting; `rsync --delete` or any removal on the server; a restart that is not graceful.

## Steps

1. **Find the server.** Read in this order: the project's `AGENTS.md` and the files in its `notes.allow`; the notes of sibling projects under `~/.local/share/machine-notes/`; key `vps` in `~/.agents/local.json`; the `Host` entries of `~/.ssh/config` (`ssh -G <alias>` prints host, port, and user, and connects to nothing). One clear answer: use it. None, or more than one: ask. A domain's DNS record is not an answer, because a proxy hides the origin.
2. **Name the web server.** On the server, it is the process that listens on ports 80 and 443: `ss -ltnp | grep -E ':(80|443) '`. OpenLiteSpeed shows as `litespeed` or `lshttpd`, Apache as `apache2` or `httpd`. Use that server's section below. Two servers, one in front of the other: the rules go in the front one. A server with no section: translate the rules, and say that this file has no tested lines for it. A hosting panel that writes the vhost files overwrites a hand edit: use the panel's own place for custom config.
3. **Record every site on the server, before.** List the domains it serves (the command is in the server's section). For each one: `curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' https://example.com/`. Keep the list. A site that answers 403 or a redirect on purpose is recorded as that.
4. **Compare, then back up.** Fetch the server's live config for this site and `diff` it against the project's copy (for example under `deploy/`). A line that only the server has came from the user, a panel, or another tool: bring it into the project's copy first. Then copy each file you will change to a directory outside the web root and outside every directory the server includes. A `.bak` file inside `sites-enabled/` loads as a second site.
5. **Change only this site.** Edit its own vhost, server block, or site block. Every other site keeps its domains, redirects, proxies, and settings. In a shared file (the main config, a listener map, an included snippet), add lines. Do not rewrite or regenerate that file.
6. **Give the site its three parts:** the block rules, the HTTPS redirect, and the security headers. A new site has them from the start. An existing site gets the parts it lacks at its next deploy. A rule or header the site already has, with another value, stays. The project's copy of the config carries the same lines.
7. **Ship only the public directory** ("What goes to the web root", below).
8. **Validate, reload, check** (below). Restore the backup when a site breaks.
9. **On Cloudflare, set its defaults** ("Cloudflare", below), then check every site again.
10. **Write it down.** The private file holds the SSH alias, the web server, the config path on the server and in the project, the backup directory, the validate and reload commands, the other sites with the status each must show, and each exception the user granted. A choice (a CSP source, a header value) is an ADR in `docs/DECISIONS.md`, without the address.

## Block rules

A request for a `.env` file (`.env`, `.env.local`, `.env.production`, and the like) or for `.git` and anything under it answers 403: at the root and in nested paths, in any letter case, whether the file exists or not. `/.well-known/`, `/environment`, `/.gitignore`, and `/.github/` do not match. The two patterns are the same for every server:

```text
(^|/)\.env(\.[^/]*)?/?$
(^|/)\.git(/.*)?$
```

Put them where no earlier rule can answer first, in every vhost of the site, the port 80 one too. Each form below ran in a container of that server on 2026-12-28 (OpenLiteSpeed 1.9.6, nginx 1.31, Apache 2.4, Caddy 2.11) against 20 paths that must answer 403 and 10 that must pass. Where a section names a form to avoid, that form failed in the same run.

### OpenLiteSpeed

In the vhost's config file under `/usr/local/lsws/conf/vhosts/`. The three block lines are the first lines of `rules`.

```text
rewrite  {
  enable                  1
  rules                   <<<END_rules
RewriteCond %{REQUEST_URI} (^|/)\.env(\.[^/]*)?/?$ [NC,OR]
RewriteCond %{REQUEST_URI} (^|/)\.git(/.*)?$ [NC]
RewriteRule ^ - [F,L]
RewriteCond %{HTTPS} !on
RewriteCond %{REQUEST_URI} !^/\.well-known/
RewriteRule ^ https://%{HTTP_HOST}%{REQUEST_URI} [R=301,L]
  END_rules
}

context / {
  location                $DOC_ROOT/
  allowBrowse             1
  extraHeaders            <<<END_extraHeaders
Header set X-Content-Type-Options nosniff
Header set X-Frame-Options DENY
Header set Referrer-Policy strict-origin-when-cross-origin
Header set Content-Security-Policy "default-src 'self'"
  END_extraHeaders
}
```

- Headers go in the vhost config, not in `.htaccess`: OpenLiteSpeed reads rewrite rules from `.htaccess` and ignores `Header` lines there.
- Sites: the `map` lines of each listener in `conf/httpd_config.conf`, and `vhDomain` and `vhAliases`.
- Validate: `/usr/local/lsws/bin/openlitespeed -t` prints the parse log. Read it for `[ERROR]`. Its exit code was 1 on a clean config, so the code says nothing.
- Reload: `/usr/local/lsws/bin/lswsctrl restart`. It is graceful, and it restarts every site on the server.

### nginx

```nginx
server {
    listen 443 ssl;
    server_name example.com;
    if ($uri ~* "(^|/)\.env(\.[^/]*)?/?$") { return 403; }
    if ($uri ~* "(^|/)\.git(/.*)?$") { return 403; }
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "DENY" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header Content-Security-Policy "default-src 'self'" always;
    # the site's own lines
}
server {
    listen 80;
    server_name example.com;
    if ($uri ~* "(^|/)\.env(\.[^/]*)?/?$") { return 403; }
    if ($uri ~* "(^|/)\.git(/.*)?$") { return 403; }
    location ^~ /.well-known/ { root /var/www/example.com; }
    location / { return 301 https://$host$request_uri; }
}
```

- The two `if` lines sit at the top of the `server` block, not in a `location ~*`: nginx skips a regex location under a `^~` prefix location.
- A `location` with its own `add_header` loses all four from the `server` level. Repeat them there, or `include` one snippet file in both places.
- Sites: `nginx -T | grep -E '^\s*server_name'`. Validate: `nginx -t`. Reload: `systemctl reload nginx`, or `nginx -s reload`.

### Apache

```apache
<VirtualHost *:443>
    ServerName example.com
    RewriteEngine On
    RewriteCond %{REQUEST_URI} (^|/)\.env(\.[^/]*)?/?$ [NC,OR]
    RewriteCond %{REQUEST_URI} (^|/)\.git(/.*)?$ [NC]
    RewriteRule ^ - [F,L]
    Header always set X-Content-Type-Options "nosniff"
    Header always set X-Frame-Options "DENY"
    Header always set Referrer-Policy "strict-origin-when-cross-origin"
    Header always set Content-Security-Policy "default-src 'self'"
    # the site's own lines
</VirtualHost>
<VirtualHost *:80>
    ServerName example.com
    RewriteEngine On
    RewriteCond %{REQUEST_URI} (^|/)\.env(\.[^/]*)?/?$ [NC,OR]
    RewriteCond %{REQUEST_URI} (^|/)\.git(/.*)?$ [NC]
    RewriteRule ^ - [F,L]
    RewriteCond %{HTTPS} !on
    RewriteCond %{REQUEST_URI} !^/\.well-known/
    RewriteRule ^ https://%{HTTP_HOST}%{REQUEST_URI} [R=301,L]
</VirtualHost>
```

- The lines sit in the `<VirtualHost>`, not in `.htaccess`: a subdirectory `.htaccess` with its own rewrite rules drops the rules of the directory above it. They need `mod_rewrite` and `mod_headers`.
- Sites: `apachectl -S`. Validate: `apachectl configtest`. Reload: `apachectl graceful`. Debian and Ubuntu name the command `apache2ctl`.

### Caddy

```caddyfile
example.com {
	@dotenv path_regexp (?i)(^|/)\.env(\.[^/]*)?/?$
	@dotgit path_regexp (?i)(^|/)\.git(/.*)?$
	handle @dotenv {
		respond 403
	}
	handle @dotgit {
		respond 403
	}
	header {
		X-Content-Type-Options nosniff
		X-Frame-Options DENY
		Referrer-Policy strict-origin-when-cross-origin
		Content-Security-Policy "default-src 'self'"
	}
	# the site's own lines
}
```

- The two `handle` blocks are the first lines of the site block, not a bare `respond @dotenv 403`: Caddy sorts its directives, and a bare `respond` runs after every `handle` block of the site.
- Caddy redirects HTTP to HTTPS and answers certificate challenges by itself. Leave `auto_https` on, and add no redirect.
- Sites: the site addresses in the Caddyfile. Validate: `caddy validate --config /etc/caddy/Caddyfile`. Reload: `systemctl reload caddy`, or `caddy reload --config /etc/caddy/Caddyfile`.

## HTTPS and headers

- HTTP answers 301 to HTTPS, except under `/.well-known/`, where a certificate authority validates over HTTP.
- A proxy that connects to the origin over plain HTTP makes that redirect loop. Give the proxy TLS to the origin.
- Each header has one source, the web server config. `X-Frame-Options` is `DENY`, or `SAMEORIGIN` when the site frames its own pages. `Referrer-Policy` is `strict-origin-when-cross-origin` or stricter.
- The Content-Security-Policy fits the site. Start from `default-src 'self'` and add each source the pages really load. Send it first as `Content-Security-Policy-Report-Only`, open every kind of page, read the browser console, then enforce it. Two CSP headers both apply: when the app sends one, the server adds none.
- `Strict-Transport-Security` waits for a yes: a browser keeps it for `max-age`.

## What goes to the web root

Upload the build output or the public directory, never the project root. The block rules are the second lock.

- These never go to the web root: `.env*`, `.git`, a database or dump (`*.sql`, `*.sqlite*`, `*.db`), a backup or archive (`*.bak`, `*.tar*`, `*.zip`), a private key (`*.pem`, `*.key`, `id_*`). An app that needs one on the server keeps it above the web root.
- Before the upload, list what would go and read it for those names: `rsync -rlptzn --itemize-changes public/ <alias>:<web root>/`.
- After the upload, this prints nothing on the server: `find <web root> \( -name '.env*' -o -name '.git' -o -name '*.sql' -o -name '*.sqlite*' -o -name '*.db' -o -name '*.bak' -o -name '*.pem' -o -name '*.key' \)`. A hit goes to the user, and so does the choice to remove it.

## Validate, reload, check

1. Validate. On an error, do not reload: fix it, or restore the backup.
2. Reload gracefully.
3. Check this site:

```sh
d=https://example.com
for p in /.env /.env.production /.git/config /a/b/.env /a/.git/HEAD /.ENV; do
  curl -s -o /dev/null -w "%{http_code} $p\n" "$d$p"                     # 403, each one
done
curl -s -o /dev/null -w '%{http_code}\n' "$d/"                           # as before
curl -s -o /dev/null -w '%{http_code}\n' "$d/.well-known/security.txt"   # not 403
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' http://example.com/   # 301 (Caddy: 308) and an https URL
curl -sI "$d/" | grep -i -E '^(x-content-type-options|x-frame-options|referrer-policy|content-security-policy):'   # four lines
```

4. Check every site: make the "before" list again and compare the two. When a line changed that you did not mean to change, restore the backup, validate, reload, check again, and tell the user what broke.

## Cloudflare (optional)

Only when the user's notes or the user say the domain is on Cloudflare. Then these are the defaults, and you set them. They are part of the site, not a suggestion.

1. **A certificate on the origin, first.** From a public authority, or a Cloudflare Origin CA one. It is in date and has the site's hostname in it. Check it on the server itself with the `--resolve` command below.
2. **SSL/TLS mode Full (strict):** `PATCH /zones/<zone>/settings/ssl` with `{"value": "strict"}`. The value `full` does not check the certificate. `flexible` is plain HTTP to the origin, and the redirect loops.
3. **The site's DNS records proxied:** `PATCH /zones/<zone>/dns_records/<record>` with `{"proxied": true}`. Only the names this site serves. A record for mail, SSH, or another service stays as it is.
4. **Always Use HTTPS on:** `PATCH /zones/<zone>/settings/always_use_https` with `{"value": "on"}`.
5. **Bot Fight Mode on:** `PUT /zones/<zone>/bot_management` with `{"fight_mode": true}`.

- Numbers 2, 4, and 5 are settings of the whole zone. Read each old value first and write it in the private file. After the change, check every site of the zone.
- Under Full (strict), an origin certificate that fails the check shows visitors error 526. Put the old mode back, then repair the certificate.
- Bot Fight Mode adds a script to every HTML page, loaded from `/cdn-cgi/challenge-platform/`, so the CSP must allow scripts from the site's own origin. It can challenge API and app traffic, and a WAF rule cannot skip it. Check the pages again, and tell the user it is on.
- The API token is where the private file says. It needs DNS, Zone Settings, and Bot Management write. Do not print it, and do not copy it into the project. With no token, say that the four are not set, and name them.
- An exception in the private file wins, for example a site that keeps Bot Fight Mode off.
- Every other DNS or CDN change waits for a yes. Another CDN has no defaults in this file.

When a firewall admits only the CDN, test the origin from the server itself: `curl -sk -o /dev/null -w '%{http_code}\n' --resolve example.com:443:127.0.0.1 https://example.com/.env`.
