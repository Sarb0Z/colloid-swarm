---
name: dynamic-security-scan
description: >
  Scans a running site or API for vulnerabilities with Nuclei and Katana, installed on the machine
  when a scan needs them: crawling, about 12,000 known-issue checks, active injection tests,
  signed-in scans, and comparison between accounts. Use for "dynamic security scan", "DAST",
  "vulnerability scan", "scan localhost", "scan staging", "nuclei", or an authorized assessment of
  a live target. It confirms scope first, proves the scan really ran, and reports findings with
  evidence and coverage gaps.
---

# Dynamic security scan

Use this skill for a running target, and `security-audit` or `pentesting` for source-only work.
Every Nuclei and Katana option stays available; the commands below are the usual run, not a limit.

## 1. Authorization

Before any request, state the scope in the conversation:

- The exact target address, and any other host the operator includes.
- The operator's authorization to test it now. Ask when it is missing; repository access, a hostname or a user role is not authorization.
- Whether test accounts were supplied, and how many. Never repeat a credential.
- For a target other than loopback, what the run sends, so the operator can exclude a part:

| Sent | Leave it out with |
|---|---|
| About 20,000 requests a full known-issue pass, twice when signed in, and 60 or more for each address with parameters; 150 a second at most | `-as` or `-tags` for fewer checks; `-rl <n>` for a slower rate |
| Over 2,000 checks that POST, PUT or DELETE, about 700 of them tagged `intrusive` | `-etags intrusive` for those; no one option removes the rest |
| Every form on the site, filled in and submitted | drop `-aff` from the crawl |
| Callback tests, which put the target's address in requests to ProjectDiscovery's public servers | `-ni`, or `-iserver` for your own server |

## 2. Tools

```sh
for tool in nuclei katana jq; do command -v "$tool" || brew install "$tool"; done
nuclei -ut   # fetch or update the official checks
```

Without Homebrew, use a release binary from the `projectdiscovery/nuclei` and `projectdiscovery/katana` GitHub repositories, or `go install github.com/projectdiscovery/nuclei/v3/cmd/nuclei@latest` and `go install github.com/projectdiscovery/katana/cmd/katana@latest`. Their Docker images cannot reach a site on the host at `localhost`; use `host.docker.internal` there.

On a machine where the tools have not run before, prove them on `scripts/practice-site.py` first. Its opening comment lists what a working scan reports.

## 3. Prepare

Shell variables and functions last one command, so repeat this block at the top of each later one, with `run` set to the folder the first one printed.

```sh
skill=.agents/skills/dynamic-security-scan
target='https://staging.example.com'   # no slash at the end
run="$(mktemp -d)"; echo "$run"; : >"$run/anonymous.headers"
signout='(?i)(log|sign)[-_]?(out|off)'
scan() {  # <name> <nuclei options...>
  local name="$1"; shift
  nuclei "$@" -no-stdin -jsonl -or -rd "none,$(cat "$run"/*.headers | cut -d: -f1 | paste -sd, -)" \
    -stats -sj -o "$run/$name.jsonl" >/dev/null 2>"$run/$name.log"
}
```

- Write each account's headers to its own file with the file tool, one `Name: value` a line: `$run/first.headers`, `$run/second.headers`. A value typed on the command line shows in the process list. For an anonymous scan only, leave out `-H` and the signed-in lines below.
- Find an address only a signed-in user can read and request it with each file (`curl -s -o /dev/null -w '%{http_code}' -H "@$run/first.headers" <address>`). Step 7 repeats it.

## 4. Crawl

```sh
katana -u "$target" -H "$run/first.headers" -fs fqdn -duf -cos "$signout" -aff -jc -fx -jsonl -silent -o "$run/crawl.jsonl" </dev/null >/dev/null
jq -r '.request.endpoint, .response.xhr_requests[]?.endpoint' "$run/crawl.jsonl" | grep -E "^$target([/?]|\$)" | sort -u >"$run/urls.txt"
```

- `</dev/null` matters: without it Katana can wait forever for a target list on standard input.
- `-fs fqdn` keeps the crawl on the target's host. Katana's default takes in every host of the domain and sends them the session. To include another authorized host, replace `fqdn` with a pattern that names each one, such as `-fs '^(staging|api)\.example\.com$'`, and widen the `grep` to match. `-cs` only narrows.
- `-duf` keeps pages with equal content. Without it Katana drops redirect links as duplicates.
- `-cos "$signout"` keeps the crawl from signing itself out. Add any other address that ends a session or deletes the account.
- For an application that renders in the browser add `-hl -xhr`.
- `crawl.jsonl` holds the session, in requests and in `Set-Cookie`. Print from it only named fields such as `.request.endpoint`, `.response.status_code` or `.response.forms`, and check cookies with `jq -r '.response.headers["Set-Cookie"] // empty' | sed -E 's/=[^;]*/=***/'`.

## 5. Scan

```sh
scan known -u "$target"
scan extra -u "$target" -t "$skill/templates"
scan known-signed-in -u "$target" -H "$run/first.headers" -fhr
scan extra-signed-in -u "$target" -H "$run/first.headers" -fhr -t "$skill/templates" -etags ends-session
scan active -im jsonl -l "$run/crawl.jsonl" -H "$run/first.headers" -fhr -dast
```

- The two `known` scans run every default check and take several minutes each: start them in the background. For a quick pass add `-as` (checks for the detected stack) or `-tags exposure,misconfig`.
- The `extra` scans run this skill's own checks. The `active` scan attacks each crawled address and form: injection, scripting, redirects, file inclusion, server-side requests.
- `-fhr` belongs on every scan that carries a session. Without it a check that follows a redirect takes a custom session header to whatever host the redirect names.
- `-or` and `-rd` keep the session out of the results: the first drops requests and responses, the second masks each header your `.headers` files name. Nuclei masks only the standard ones by itself. `-no-stdin` stops Nuclei waiting minutes for a target list that a background shell never sends.
- Attack the routes you know from the code that the crawl did not reach: write them, with parameters, to `$run/added.txt` and run `scan added -l "$run/added.txt" -H "$run/first.headers" -fhr -dast`.
- Reach further when the scope allows it: `-headless` for browser checks, `-code` for code templates, `-itags dos,fuzz,bruteforce` for the groups Nuclei leaves out by default, `-fa high` for more payloads.

An OpenAPI file sends every operation it lists, DELETE included, to the servers it names, not to `$target`. Copy it to `$run/openapi.yaml`, set `servers` to the one entry `$target`, delete any `servers` inside a path or an operation, and read the copy back before the run:

```sh
grep -n -A3 'servers' "$run/openapi.yaml"
cd "$run" && scan api -im openapi -l openapi.yaml -sfv -H "$run/first.headers" -fhr -dast
```

`-sfv` fills missing examples with placeholder values; pass real ones with `-V name=value`.

## 6. Compare accounts

The tools do not compare accounts. With two or more, request each address one account reached under the others and with no session, and compare status and content:

```sh
while read -r url; do
  echo "$url"
  for who in anonymous first second; do
    printf '  %s %s\n' "$who" "$(curl -s -o "$run/$who.body" -w '%{http_code} %{size_download}' -H "@$run/$who.headers" "$url")"
  done
  cmp -s "$run/first.body" "$run/second.body" && echo '  same content for both accounts'
done <"$run/urls.txt"
```

Private content that a second account or no account receives is a finding. Crawl as the higher role to list its addresses, then request them as the lower one.

## 7. Prove the scan ran

Nuclei exits 0 with an empty result when the target is down, so an empty file proves nothing. Before calling any part clean:

- Repeat the signed-in request from step 3. A changed status means a check ended the session. Sign in again, find the request in a rerun with `-tlog "$run/sent.log"`, leave its template out with `-eid <id>`, and rerun the signed-in scans.
- Read the last `"requests"` line of each `.log`: `requests`, `errors` and `total`. Search the log for `unresponsive`: Nuclei stopped sending to that host. Fix the cause and rerun, or report the part as not covered.
- Check that `urls.txt` holds signed-in pages, and `crawl.jsonl` the forms you expect.

## 8. Judge

Read `references/attack-classes.md` for the classes that match what the crawl found. It covers what no tool decides alone: access control, tenant isolation, business logic, payments, webhooks. A finding cites scan evidence, names the address, and carries severity and confidence. Confirm a tool's match with one request of your own before reporting it as high or critical. Never infer a vulnerability from an untested route.

## 9. Report and clean up

1. **Scope:** target, accounts used by role, what the operator excluded.
2. **Coverage:** addresses and forms crawled, requests and errors for each scan, and each class not tested with its reason. JSON and other request bodies the crawl did not see are not tested: say so.
3. **Findings:** highest severity first, with evidence, impact and remediation. Write `No verified findings` when evidence supports none.
4. **Next action:** the one fix or operator step that matters most.

Then delete `$run`. Keep a results file only when the operator asks for it.

A scan proves only the coverage it lists, never that the target is secure.
